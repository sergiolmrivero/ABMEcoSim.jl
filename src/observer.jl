# Observers (EcoSimpy's observer.py) on top of Ark's `Observer`: one per agent
# type and role with has_observer, and one per space with has_observer. Each
# `SimObserver` holds an Ark observer of the event OnSample (event.jl), that
# records its agents or space whenever the schedule samples.
#
# This file is in charge of the observed variables (those with
# "observed": true in the first scenario, bound to component fields or
# getters), of the buffers and of the output files. Rows are buffered during
# a run and written at its end (in the order of the scenarios and runs, also
# with parallel runs) to
#     runs/<simulation_name>_<observer_name>_<YYYY-MM-DDTHH_MM>.parquet
# Parquet (the default): written with Parquet2.jl, zstd-compressed, one row
# group per block of rows (the rows of a run), as EcoSimpy's observers
# (pyarrow); pandas reads them with `pd.read_parquet(file)`, Julia with
# `read_observations(file)`. `output=:csv` writes CSV files instead.
# Columns: simulation, observer, scenario, run, step, [sim_time], time,
# agent_name/space_name, [agent_role], one column per variable (Float64 for
# numbers, NaN when the entity lacks the variable; String otherwise).

#################################
### Buffers
#################################

mutable struct ObsBuffer
    scenario::Vector{String}
    run::Vector{Int}
    step::Vector{Int}
    sim_time::Vector{Float64}
    time::Vector{String}
    entity::Vector{String}
    role::Vector{String}
    values::Vector{AbstractVector}
    typed::BitVector
end

ObsBuffer(nvars::Int) = ObsBuffer(String[], Int[], Int[], Float64[], String[], String[], String[],
                                  AbstractVector[Float64[] for _ in 1:nvars], falses(nvars))

nrows(b::ObsBuffer) = length(b.run)

function Base.empty!(b::ObsBuffer)
    for f in (:scenario, :run, :step, :sim_time, :time, :entity, :role)
        empty!(getfield(b, f))
    end
    foreach(empty!, b.values)
    return b
end

#################################
### Observers
#################################

abstract type AbstractSink end

"""
    SimObserver

Records the observed variables of the agents of a type and role
(`kind == :agent`) or of a space (`kind == :space`). `ark` is its Ark
`Observer` of the event `OnSample` (`nothing` before it is registered).
"""
mutable struct SimObserver
    name::String
    kind::Symbol
    target::String          # agent type or space name
    role::String
    vars::Vector{String}
    type_index::Int
    bindings::Vector{Union{Nothing,Binding}}
    with_sim_time::Bool
    buffer::ObsBuffer
    filename::String
    sink::Union{Nothing,AbstractSink}
    rows::Int
    closed::Bool
    ark::Any
end

agent_observer_name(agent_type, role=DEFAULT_ROLE) =
    role == DEFAULT_ROLE ? "$(agent_type)_obs1" : "$(agent_type)_$(role)_obs1"

function SimObserver(name, kind, target, role, vars, type_index, bindings, with_sim_time, filename)
    return SimObserver(name, kind, target, role, vars, type_index, bindings, with_sim_time,
                       ObsBuffer(length(vars)), filename, nothing, 0, false, nothing)
end

Base.show(io::IO, obs::SimObserver) =
    print(io, "SimObserver(\"", obs.name, "\", :", obs.kind, ", vars=", obs.vars, ")")

"""
    register!(obs::SimObserver, sim)

Creates the Ark observer of `OnSample` that records `obs` in the world of
`sim`.
"""
function Ark.register!(obs::SimObserver, sim::AbstractSimulation)
    obs.ark === nothing || throw(InvalidStateException("observer $(obs.name) is already registered", :registered))
    obs.ark = ark_observer!(_ -> record!(obs, sim), sim, OnSample)
    push!(sim.ark_observers, obs.ark)
    return obs
end

"""
    create_observers!(sim, scenario)

Creates the observers of the simulation (agent types and roles, and spaces,
with `has_observer`) with the observed variables of `scenario`, and
registers them in the world.
"""
function create_observers!(sim::AbstractSimulation, scn)
    stamp = Dates.format(Dates.now(), "yyyy-mm-ddTHH_MM")
    ext = sim.output == :parquet ? "parquet" : "csv"
    file(obs_name) = joinpath(sim.path_to_runs, "$(sim.name)_$(obs_name)_$(stamp).$(ext)")
    with_time = sim.schedule isa EventSchedule
    done = Set{Tuple{Int,String}}()
    for pop in sim.populations
        pop.has_observer || continue
        key = (pop.type_index, pop.role)
        key in done && continue
        push!(done, key)
        t = sim.spec.agent_types[pop.type_index]
        vars = observed_vars(get(scn.agents_init, t.name, nothing))
        bindings = Union{Nothing,Binding}[resolve_binding(t, v) for v in vars]
        name = agent_observer_name(t.name, pop.role)
        push!(sim.observers, SimObserver(name, :agent, t.name, pop.role, vars, pop.type_index,
                                         bindings, with_time, file(name)))
    end
    for (name, def) in sim.model_defs["spaces"]
        def["has_observer"] || continue
        vars = observed_vars(get(scn.spaces_init, name, get(scn.spaces_init, def["space_type"], nothing)))
        oname = "$(name)_obs1"
        push!(sim.observers, SimObserver(oname, :space, name, "", vars, 0,
                                         Union{Nothing,Binding}[], with_time, file(oname)))
    end
    foreach(obs -> register!(obs, sim), sim.observers)
    return sim.observers
end

"Names of the variables with `observed: true`."
observed_vars(vars) = vars === nothing ? String[] : String[v.name for v in values(vars) if v.observed]

"""
    observe!(sim)

Samples the simulation: emits the Ark event `OnSample`, so every observer
records its agents or space (the schedules do it at each step).
"""
Ark.observe!(sim::AbstractSimulation) = emit!(sim, OnSample)

#################################
### Recording
#################################

"Records the current state of the agents or the space of an observer."
function record!(obs::SimObserver, sim::AbstractSimulation)
    obs.closed && return nothing
    if obs.kind == :agent
        T = typeof(sim.spec.agent_types[obs.type_index].tag)
        ents = _entities_with(sim.world, T, sim.role_entities[(obs.type_index, obs.role)])
        observe_agents!(obs, sim, ents)
    else
        observe_space!(obs, sim, sim.spaces[obs.target])
    end
    return nothing
end

function _push_meta!(obs::SimObserver, sim, entity_name, role, n=1)
    b = obs.buffer
    scenario = sim.active_scenario.name
    t = sim.wall_time
    for _ in 1:n
        push!(b.scenario, scenario)
        push!(b.run, sim.run_nr)
        push!(b.step, current_step(sim))
        push!(b.sim_time, sim_time(sim))
        push!(b.time, t)
        push!(b.role, role)
    end
    entity_name isa AbstractVector ? append!(b.entity, entity_name) : push!(b.entity, entity_name)
    return nothing
end

# a column takes the type of the first value that is not `nothing`:
# Float64 for numbers, String otherwise (the type is kept between runs)
function _column_for!(b::ObsBuffer, j::Int, value)
    col = b.values[j]
    if !b.typed[j] && value !== nothing
        b.typed[j] = true
        if !(value isa Real)
            col = String["" for _ in col]
            b.values[j] = col
        end
    end
    return col
end

_cell(::Type{Float64}, v::Real) = Float64(v)
_cell(::Type{Float64}, v) = NaN
_cell(::Type{String}, v) = v === nothing ? "" : string(v)

# agents: one function call per variable (specialized on the component type
# and getter), then a loop over the entities
function _append_agent_values!(col::Vector{T}, world, ents::Vector{Entity}, ::Type{C}, getter::G) where {T,C,G}
    @inbounds for e in ents
        push!(col, _cell(T, getter(get_components(world, e, (C,))[1])))
    end
    return col
end

function observe_agents!(obs::SimObserver, sim, ents::Vector{Entity})
    isempty(ents) && return
    names = [agent_name(sim, e) for e in ents]
    _push_meta!(obs, sim, names, obs.role, length(ents))
    b = obs.buffer
    for (j, binding) in enumerate(obs.bindings)
        if binding === nothing
            col = b.values[j]
            append!(col, fill(col isa Vector{Float64} ? NaN : "", length(ents)))
        else
            first_value = binding.getter(get_components(sim.world, ents[1], (binding.component,))[1])
            col = _column_for!(b, j, first_value)
            _append_agent_values!(col, sim.world, ents, binding.component, binding.getter)
        end
    end
    obs.rows += length(ents)
    return nothing
end

function observe_space!(obs::SimObserver, sim, space)
    _push_meta!(obs, sim, obs.target, "")
    b = obs.buffer
    for (j, var) in enumerate(obs.vars)
        value = observe_value(space, var)
        col = _column_for!(b, j, value)
        push!(col, _cell(eltype(col), value))
    end
    obs.rows += 1
    return nothing
end

#################################
### Columns
#################################

function _columns(obs::SimObserver, sim_name::String, buffer::ObsBuffer)
    n = nrows(buffer)
    cols = Pair{String,AbstractVector}[
        "simulation" => fill(sim_name, n),
        "observer" => fill(obs.name, n),
        "scenario" => buffer.scenario,
        "run" => buffer.run,
        "step" => buffer.step,
    ]
    obs.with_sim_time && push!(cols, "sim_time" => buffer.sim_time)
    push!(cols, "time" => buffer.time)
    if obs.kind == :agent
        push!(cols, "agent_name" => buffer.entity, "agent_role" => buffer.role)
    else
        push!(cols, "space_name" => buffer.entity)
    end
    for (var, col) in zip(obs.vars, buffer.values)
        push!(cols, var => col)
    end
    return cols
end

#################################
### Parquet files (the default)
#################################

mutable struct ParquetSink <: AbstractSink
    io::IO
    writer::Parquet2.FileWriter
end

function parquet_sink(filename::AbstractString)
    io = open(filename, "w")
    return ParquetSink(io, Parquet2.FileWriter(io, filename; compression_codec=:zstd))
end

function write_block!(sink::ParquetSink, cols::Vector{Pair{String,AbstractVector}})
    table = NamedTuple{Tuple(Symbol(first(c)) for c in cols)}(Tuple(copy(last(c)) for c in cols))
    Parquet2.writetable!(sink.writer, table)
    return nothing
end

function close_sink!(sink::ParquetSink)
    Parquet2.finalize!(sink.writer)
    close(sink.io)
end

"""
    read_observations(file) -> NamedTuple of columns

Reads a Parquet observation file of ABMEcoSim (with Parquet2.jl).

The file is read into memory instead of being memory-mapped, so it is not kept
open: on Windows a mapped file cannot be deleted or overwritten, which would make
a later `Simulation` on the same app fail while cleaning its `runs` folder.
"""
read_observations(file::AbstractString) =
    Tables.columntable(Parquet2.Dataset(file; use_mmap=false))

#################################
### CSV files (output=:csv)
#################################

"Writes CSV (`output=:csv`)."
mutable struct CSVSink <: AbstractSink
    io::IO
    header::Bool
end

# each column is formatted by a method specialized on its element type (in
# parallel over the columns when Julia has several threads); the rows are then
# assembled from the strings
_csv_text(x::AbstractString) =
    any(c -> c in (',', '"', '\n'), x) ? string('"', replace(x, "\"" => "\"\""), '"') : String(x)
_csv_text(x::Float64) = isnan(x) ? "" : string(x)
_csv_text(x) = string(x)
_format_column(v::AbstractVector) = String[_csv_text(x) for x in v]

function write_block!(sink::CSVSink, cols::Vector{Pair{String,AbstractVector}})
    io = sink.io
    if !sink.header
        join(io, (_csv_quote(first(c)) for c in cols), ',')
        println(io)
        sink.header = true
    end
    text = Vector{Vector{String}}(undef, length(cols))
    Threads.@threads for k in eachindex(cols)
        text[k] = _format_column(last(cols[k]))
    end
    n = isempty(text) ? 0 : length(text[1])
    buf = IOBuffer()
    for i in 1:n
        for k in eachindex(text)
            k > 1 && write(buf, ',')
            write(buf, text[k][i])
        end
        write(buf, '\n')
        if buf.size > 1 << 22          # 4 MiB blocks
            write(io, take!(buf))
        end
    end
    write(io, take!(buf))
    return nothing
end
_csv_quote(s) = any(c -> c in (',', '"'), s) ? "\"" * replace(s, "\"" => "\"\"") * "\"" : s

close_sink!(sink::CSVSink) = close(sink.io)

#################################
### Writing
#################################

"""
    flush!(obs, sim[, buffer])

Writes the buffered rows (or those of `buffer`, e.g. of a run executed in
another thread) to the observer's file and empties the buffer.
"""
function flush!(obs::SimObserver, sim, buffer::ObsBuffer=obs.buffer)
    obs.closed && throw(ErrorException("observer $(obs.name) is closed"))
    nrows(buffer) == 0 && return 0
    if obs.sink === nothing
        obs.sink = sim.output == :parquet ? parquet_sink(obs.filename) :
                   CSVSink(open(obs.filename, "w"), false)
    end
    n = nrows(buffer)
    write_block!(obs.sink, _columns(obs, sim.name, buffer))
    empty!(buffer)
    return n
end

"Writes the buffers of every observer (or the `buffers` of a run, in the order of the observers)."
function flush_observers!(sim::AbstractSimulation, buffers=nothing)
    sim.write_files || return nothing
    if buffers === nothing
        foreach(o -> flush!(o, sim), sim.observers)
    else
        foreach(((o, b),) -> flush!(o, sim, b), zip(sim.observers, buffers))
    end
    return nothing
end

"The buffers of the observers (the result of a run executed in another thread)."
observer_buffers(sim::AbstractSimulation) = ObsBuffer[o.buffer for o in sim.observers]

"""
    close_observer!(obs) -> filename or nothing

Closes the file of the observer (it records nothing more). Returns the file
name, or `nothing` if nothing was written.
"""
function close_observer!(obs::SimObserver)
    obs.closed && return obs.sink === nothing ? nothing : obs.filename
    obs.closed = true
    obs.sink === nothing && return nothing
    close_sink!(obs.sink)
    return obs.filename
end

"Closes the observers and prints the files written."
function close_observers!(sim::AbstractSimulation)
    sim.write_files || return nothing
    for obs in sim.observers
        file = close_observer!(obs)
        file === nothing || println("Observer $(obs.name): $file")
    end
    return nothing
end
