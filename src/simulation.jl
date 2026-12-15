# The simulation: reads the application files, builds the Ark world with the
# agents, the spaces and the observers, and runs the scenarios (EcoSimpy's
# simulation.py and scenario.py).

#################################
### Scenarios and populations
#################################

"""
    Scenario

A scenario of `scenarios.json`: its parameters (`params`), its variables
(`vars`, drawn into `values` at the start of the scenario) and the variables
of the spaces and agents. Read the values with [`param`](@ref).
"""
mutable struct Scenario
    name::String
    params::ODict
    vars::JSON.Object{String,EntityVar}
    values::Dict{String,Any}
    agents_init::Dict{String,JSON.Object{String,EntityVar}}
    spaces_init::Dict{String,JSON.Object{String,EntityVar}}
    no_of_runs::Int
    no_of_steps::Float64
    step_unit::String
    step_interval::Float64
    reset_each_run::Bool
    reset_spaces_each_run::Bool
end

function Scenario(name::String, def::AbstractDict)
    params = def["scenario_parameters"]
    vars = JSON.Object{String,EntityVar}()
    for (_, group) in def["scenario_variables"]   # the group name is not used
        for (k, v) in entity_vars(group)
            vars[k] = v
        end
    end
    init(d) = Dict{String,JSON.Object{String,EntityVar}}(k => entity_vars(v) for (k, v) in d)
    unit = String(get(params, "step_unit", "step"))
    unit in ("step", "time") || throw(ArgumentError("scenario $name: unknown step_unit $unit"))
    interval = Float64(get(params, "step_interval", 1))
    unit == "step" && !isinteger(interval) &&
        throw(ArgumentError("scenario $name: step_interval must be a whole number with step_unit \"step\""))
    return Scenario(name, params, vars, Dict{String,Any}(), init(def["agents_init"]),
                    init(def["spaces_init"]), Int(get(params, "no_of_runs", 1)),
                    Float64(get(params, "no_of_steps", 10)), unit, interval,
                    get(params, "reset_each_run", false) == true,
                    get(params, "reset_spaces_each_run", false) == true)
end

struct Population
    prefix::String
    type_index::Int
    role::String
    spaces::Vector{String}
    no_of_agents::Int
    has_observer::Bool
end

#################################
### Simulation
#################################

"""
    Simulation(app_dir, spec; config_file="config.json", model_file="model.json",
               scenarios_file="scenarios.json", clean_run=true, seed=nothing,
               output=:parquet)

A batch simulation of the application in `app_dir` (the same files as
EcoSimpy) with the model `spec`. `seed` (default: `seed` of
`simulation_parameters`) makes the simulation reproducible. `output` is
`:parquet` (the default: zstd-compressed, as EcoSimpy) or `:csv`.

Fields used by models: `world` (the Ark `World`), `rng` (the generator of the
simulation), `active_scenario`, `schedule`, `run_nr`, `observers` (the
`SimObserver`s), `ark_observers` (the Ark `Observer`s registered by the
simulation in `world`).
"""
mutable struct Simulation{W<:World,TT<:Tuple} <: AbstractSimulation
    spec::ModelSpec
    world::W
    tags::TT
    app_dir::String
    files::NTuple{3,String}
    config::ODict
    model_defs::ODict
    scenarios_defs::ODict
    path_to_runs::String
    name::String
    model_name::String
    seed::UInt64
    seeded::Bool
    rng::Xoshiro
    output::Symbol
    write_files::Bool
    scenarios::Vector{Scenario}
    active_scenario::Union{Nothing,Scenario}
    schedule::AbstractSchedule
    spaces::JSON.Object{String,AbstractSpace}
    space_members::Dict{String,Vector{Entity}}
    populations::Vector{Population}
    role_entities::Dict{Tuple{Int,String},Entity}
    names::Dict{Entity,String}
    observers::Vector{SimObserver}
    ark_observers::Vector{Any}
    run_nr::Int
    wall_time::String
    deferred::Vector{Any}
    initialized::Bool
end

function Simulation(app_dir::AbstractString, spec::ModelSpec;
                    config_file="config.json", model_file="model.json",
                    scenarios_file="scenarios.json", clean_run::Bool=true,
                    seed=nothing, output::Symbol=:parquet, write_files::Bool=true)
    output in (:csv, :parquet) || throw(ArgumentError("output must be :csv or :parquet"))
    config = read_json(joinpath(app_dir, config_file))
    paths = config["paths"]
    model_defs = normalize_model_defs(read_json(joinpath(paths["models"], model_file)))
    scenarios_defs = normalize_scenarios_defs(read_json(joinpath(paths["scenarios"], scenarios_file)))
    seed = something(seed, get(model_defs["simulation_parameters"], "seed", nothing), Some(nothing))
    seeded = seed !== nothing
    seed = seeded ? UInt64(seed) : (time_ns() % UInt64)
    capacity = maximum((d["no_of_agents"] for d in values(model_defs["agents"])); init=128)
    world = build_world(spec; initial_capacity=max(capacity, 16))
    tags = Tuple(t.tag for t in spec.agent_types)
    runs = String(paths["runs"])
    if clean_run && write_files && isdir(runs)
        for f in readdir(runs)
            (endswith(f, ".csv") || endswith(f, ".parquet")) && rm(joinpath(runs, f))
        end
    end
    sim = Simulation(spec, world, tags, String(app_dir), (config_file, model_file, scenarios_file),
                     config, model_defs, scenarios_defs, runs, "", "", seed, seeded,
                     seeded ? Xoshiro(derived_seed(seed)) : Xoshiro(), output, write_files,
                     Scenario[], nothing, SystemSchedule(), JSON.Object{String,AbstractSpace}(),
                     Dict{String,Vector{Entity}}(), Population[], Dict{Tuple{Int,String},Entity}(),
                     Dict{Entity,String}(), SimObserver[], Any[], 0, "", Any[], false)
    return sim
end

Base.show(io::IO, sim::Simulation) =
    print(io, "Simulation(\"", sim.name, "\", agents=", length(sim.names),
          ", spaces=", length(sim.spaces), ", scenarios=", length(sim.scenarios), ")")

#################################
### Accessors for models
#################################

"Current time of the schedule."
sim_time(sim::Simulation) = sim.schedule.now
"Current step (tick) of the schedule."
current_step(sim::Simulation) = sim.schedule.step

"""
    param(sim, name[, default])

A parameter or variable of the running scenario (`scenario_parameters` and
`scenario_variables`). For hot loops prefer a typed struct
(`params_type!`).
"""
function param(sim::Simulation, name::AbstractString, default=_NODEFAULT)
    scn = sim.active_scenario
    haskey(scn.values, name) && return scn.values[name]
    haskey(scn.params, name) && return scn.params[name]
    default === _NODEFAULT && throw(KeyError(name))
    return default
end
param(sim::Simulation, name::Symbol, default=_NODEFAULT) = param(sim, string(name), default)
const _NODEFAULT = :__no_default__

"The typed parameters of the scenario (see `params_type!`)."
params(sim::Simulation, ::Type{T}) where {T} = get_resource(sim.world, T)

"The space named `name` (typed with `T`)."
space(sim::Simulation, name::AbstractString) = sim.spaces[name]
space(sim::Simulation, name::AbstractString, ::Type{T}) where {T} = sim.spaces[name]::T

"The agents in a space (`Space.agents` of EcoSimpy)."
members(sim::Simulation, space_name::AbstractString) = sim.space_members[space_name]

"Name of an agent: `<agent_prefix>_<number>`."
agent_name(sim::Simulation, e::Entity) = sim.names[e]

"Index of the agent type of an entity (the order of `agent_type!`)."
agent_type_index(sim::Simulation, e::Entity) = Int(component(sim.world, e, AgentInfo).type)

"Name of the agent type of an entity."
agent_type_name(sim::Simulation, e::Entity) = sim.spec.agent_types[agent_type_index(sim, e)].name

"Role of an agent."
agent_role(sim::Simulation, e::Entity) = sim.populations[component(sim.world, e, AgentInfo).population].role

"""
    role_entity(sim, agent_type, role=DEFAULT_ROLE)

The entity that represents a role of an agent type: the target of the
`RoleOf` relation of its agents.
"""
function role_entity(sim::Simulation, agent_type, role::AbstractString=DEFAULT_ROLE)
    ti = findfirst(t -> t.tag isa agent_type || t.name == string(agent_type), sim.spec.agent_types)
    ti === nothing && throw(ArgumentError("unknown agent type $agent_type"))
    return sim.role_entities[(ti, String(role))]
end

"The generator of an agent (`ModelSpec(agent_rng=true)`)."
agent_rng(sim::Simulation, e::Entity) = component(sim.world, e, AgentRNG).rng

"""
    agents_of(sim, Tag) -> Vector{Entity}

The agents of a type (a new vector; iterate a `Query` with `with=(Tag,)` in
hot code).
"""
agents_of(sim::Simulation, ::Type{T}) where {T} = _entities_with(sim.world, T)
agents_of(sim::Simulation, ::Type{T}, role::AbstractString) where {T} =
    _entities_with(sim.world, T, role_entity(sim, T, role))

function _entities_with(world::World, ::Type{T}) where {T}
    v = Entity[]
    for (es,) in Query(world, (); with=(T,))
        append!(v, es)
    end
    return v
end
function _entities_with(world::World, ::Type{T}, role::Entity) where {T}
    v = Entity[]
    for (es,) in Query(world, (); with=(T, RoleOf => role))
        append!(v, es)
    end
    return v
end

"Number of agents in the simulation."
no_of_agents(sim::Simulation) = length(sim.names)

#################################
### Structural changes
#################################

"""
    defer!(f, sim)

Runs `f(sim)` after the current system or event: for structural changes
(creating or removing agents) decided inside a query, while the world is
locked.
"""
defer!(f, sim::Simulation) = (push!(sim.deferred, f); nothing)

function apply_deferred!(sim::Simulation)
    i = 1
    while i <= length(sim.deferred)       # deferred actions may defer others
        sim.deferred[i](sim)
        i += 1
    end
    empty!(sim.deferred)
    return nothing
end

function _new_agent!(sim::Simulation, pop_index::Int, number::Int)
    pop = sim.populations[pop_index]
    t = sim.spec.agent_types[pop.type_index]
    comps = Any[t.tag, AgentInfo(pop.type_index, pop_index, number)]
    append!(comps, _fresh.(t.components))
    sim.spec.agent_rng && push!(comps, AgentRNG(Xoshiro(0)))
    push!(comps, RoleOf() => sim.role_entities[(pop.type_index, pop.role)])
    e = new_entity!(sim.world, Tuple(comps))
    sim.names[e] = "$(pop.prefix)_$(number)"
    for s in pop.spaces
        if haskey(sim.space_members, s)
            push!(sim.space_members[s], e)
        else
            println("There is no space $s for agent $(sim.names[e]) (simulation.jl)")
        end
    end
    return e
end

"""
    create_agent!(sim, agent_prefix; number=nothing) -> Entity

Creates an agent of a population during a run (EcoSimpy's `AgentCreator`
followed by `initialize_one_agent_vars`): it gets the prototype components,
the variables of the running scenario and its generator. Not inside a query
(use [`defer!`](@ref)).
"""
function create_agent!(sim::Simulation, prefix::AbstractString; number=nothing)
    is_locked(sim.world) && throw(ArgumentError("the world is locked (inside a query): use defer!"))
    pi = findfirst(p -> p.prefix == prefix, sim.populations)
    pi === nothing && throw(ArgumentError("unknown population $prefix"))
    if number === nothing
        number = 0
        for (e, n) in sim.names
            startswith(n, prefix * "_") && (number = max(number, parse(Int, n[length(prefix)+2:end]) + 1))
        end
    end
    e = _new_agent!(sim, pi, number)
    t = sim.spec.agent_types[sim.populations[pi].type_index]
    vars = get(sim.active_scenario.agents_init, t.name, nothing)
    vars === nothing || _set_agent_vars!(sim, e, _agent_bindings(t, vars))
    _seed_agent_rng!(sim, e)
    return e
end

"""
    kill_agent!(sim, entity)

Removes an agent from the simulation and from its spaces (deferred to the
end of the query when the world is locked). Its pending events are skipped.
"""
function kill_agent!(sim::Simulation, e::Entity)
    if is_locked(sim.world)
        defer!(s -> kill_agent!(s, e), sim)
        return nothing
    end
    is_alive(sim.world, e) || return nothing
    for members in values(sim.space_members)
        filter!(!=(e), members)
    end
    delete!(sim.names, e)
    remove_entity!(sim.world, e)
    return nothing
end

"Adds an agent to a space."
enter_space!(sim::Simulation, e::Entity, space_name::AbstractString) =
    (e in sim.space_members[space_name] || push!(sim.space_members[space_name], e); nothing)
"Removes an agent from a space."
exit_space!(sim::Simulation, e::Entity, space_name::AbstractString) =
    (filter!(!=(e), sim.space_members[space_name]); nothing)

#################################
### Variables
#################################

function _agent_bindings(t::AgentTypeSpec, vars)
    out = Tuple{EntityVar,Union{Nothing,Binding}}[]
    for v in values(vars)
        push!(out, (v, resolve_binding(t, v.name)))
    end
    return out
end

function _set_agent_vars!(sim::Simulation, e::Entity, bindings)
    for (var, b) in bindings
        (b === nothing || b.setter === nothing) && continue
        value = generate_value(sim.rng, var)
        old = get_components(sim.world, e, (b.component,))[1]
        set_components!(sim.world, e, (b.setter(old, value),))
    end
    return nothing
end

"Draws the variables of the agents of every type of the scenario (one draw per agent)."
function draw_agent_vars!(sim::Simulation, scn::Scenario)
    for t in sim.spec.agent_types
        vars = get(scn.agents_init, t.name, nothing)
        vars === nothing && continue
        bindings = _agent_bindings(t, vars)
        for e in _entities_with(sim.world, typeof(t.tag))
            _set_agent_vars!(sim, e, bindings)
        end
    end
    return nothing
end

"Draws the variables of the spaces (an entry for the space name takes precedence over its type)."
function draw_space_vars!(sim::Simulation, scn::Scenario)
    for (name, obj) in sim.spaces
        vars = get(scn.spaces_init, name, get(scn.spaces_init, _space_type(sim, name), nothing))
        vars === nothing && continue
        for v in values(vars)
            set_space_var!(obj, v.name, generate_value(sim.rng, v))
        end
    end
    return nothing
end

_space_type(sim::Simulation, name) = sim.model_defs["spaces"][name]["space_type"]

function draw_scenario_vars!(sim::Simulation, scn::Scenario)
    empty!(scn.values)
    for (name, v) in scn.vars
        scn.values[name] = generate_value(sim.rng, v)
    end
    T = sim.spec.params_type
    T === nothing && return nothing
    vals = map(fieldnames(T)) do f
        k = string(f)
        haskey(scn.values, k) ? scn.values[k] : haskey(scn.params, k) ? scn.params[k] :
            throw(ArgumentError("scenario $(scn.name) has no parameter or variable $k for $T"))
    end
    p = T((convert(fieldtype(T, i), v) for (i, v) in enumerate(vals))...)
    has_resource(sim.world, T) ? set_resource!(sim.world, p) : add_resource!(sim.world, p)
    return nothing
end

#################################
### Seeds
#################################

"""
    seed_run!(sim, scenario_name, run_nr=nothing)

With a seed, reseeds `sim.rng` from the seed, the scenario and the run, so a
run draws the same numbers whatever was executed before it (also in another
thread). Without a seed it does nothing.
"""
function seed_run!(sim::Simulation, scenario_name, run_nr=nothing)
    sim.seeded || return nothing
    s = derived_seed(sim.seed, scenario_name, run_nr === nothing ? "" : run_nr)
    Random.seed!(sim.rng, s)
    return s
end

function _seed_agent_rng!(sim::Simulation, e::Entity)
    sim.spec.agent_rng || return
    scn = sim.active_scenario
    Random.seed!(component(sim.world, e, AgentRNG).rng,
                 derived_seed(sim.seed, "agent", sim.names[e], scn === nothing ? "" : scn.name, sim.run_nr))
end

#################################
### Initialization
#################################

"""
    initialize_simulation!(sim)

Creates the schedule, the scenarios, the spaces (with the variables of the
first scenario), the agents (types with variables in `agents_init` of the
first scenario), the observers and the Ark observers of the schedule and of
the spec (`on_event!`).
"""
function initialize_simulation!(sim::Simulation)
    sim.initialized && return sim
    defs = sim.model_defs
    sim.name = String(get(defs, "simulation_name", "simulation"))
    sim.model_name = String(get(defs, "model_name", sim.name))
    sim.schedule = create_schedule(defs["schedule"])
    for (name, def) in sim.scenarios_defs["scenarios"]
        push!(sim.scenarios, Scenario(String(name), def))
    end
    isempty(sim.scenarios) && throw(ArgumentError("there is no scenario"))
    first_scn = sim.scenarios[1]
    sim.active_scenario = first_scn
    _create_spaces!(sim)
    draw_space_vars!(sim, first_scn)
    _create_agents!(sim, first_scn)
    draw_agent_vars!(sim, first_scn)
    register_schedule_observers!(sim)
    create_observers!(sim, first_scn)
    register_spec_observers!(sim)
    sim.initialized = true
    return sim
end

function _create_spaces!(sim::Simulation)
    for (name, def) in sim.model_defs["spaces"]
        stype = def["space_type"]
        haskey(sim.spec.space_types, stype) ||
            throw(ArgumentError("space type $stype of space $name is not declared (space_type!)"))
        obj = sim.spec.space_types[stype]()
        sim.spaces[name] = obj
        sim.space_members[name] = Entity[]
        has_resource(sim.world, typeof(obj)) || add_resource!(sim.world, obj)
    end
end

function _create_agents!(sim::Simulation, scn::Scenario)
    types = Dict(t.name => i for (i, t) in enumerate(sim.spec.agent_types))
    for name in keys(scn.agents_init)
        haskey(types, name) || println("There is no agent of type $name in the model (simulation.jl)")
    end
    for (prefix, def) in sim.model_defs["agents"]
        atype = def["agent_type"]
        haskey(types, atype) || throw(ArgumentError("agent type $atype of $prefix is not declared (agent_type!)"))
        haskey(scn.agents_init, atype) || continue        # EcoSimpy: only the types with variables
        ti = types[atype]
        role = String(def["agent_role"])
        key = (ti, role)
        haskey(sim.role_entities, key) || (sim.role_entities[key] = new_entity!(sim.world, ()))
        push!(sim.populations, Population(prefix, ti, role, def["agent_spaces"],
                                          def["no_of_agents"], def["has_observer"]))
        pi = length(sim.populations)
        for n in 0:def["no_of_agents"]-1
            _new_agent!(sim, pi, n)
        end
    end
    # unbound variables
    for t in sim.spec.agent_types
        vars = get(scn.agents_init, t.name, nothing)
        vars === nothing && continue
        for v in values(vars)
            resolve_binding(t, v.name) === nothing &&
                println("Variable $(v.name) of $(t.name) has no component field nor binding: ignored (simulation.jl)")
        end
    end
end

#################################
### Running
#################################

"""
    execute_simulation!(sim; parallel_runs=nothing)

`initialize_simulation!` followed by `run_simulation!`.
"""
execute_simulation!(sim::Simulation; parallel_runs=nothing) =
    (initialize_simulation!(sim); run_simulation!(sim; parallel_runs=parallel_runs))

"""
    run_simulation!(sim; parallel_runs=nothing)

Runs every scenario. With `parallel_runs = N > 1` (default: `parallel_runs`
of `simulation_parameters`) the independent runs of a scenario
(`reset_each_run` or a single run) are executed in `N` tasks on Julia
threads (start Julia with `-t N`), each with its own `Simulation` and Ark
world; the observations are written in the order of the runs, so the files
are the same as in a serial execution with the same seed.
"""
function run_simulation!(sim::Simulation; parallel_runs=nothing)
    sim.initialized || initialize_simulation!(sim)
    n = something(parallel_runs, get(sim.model_defs["simulation_parameters"], "parallel_runs", 1))
    (n isa Integer && n >= 1) || throw(ArgumentError("parallel_runs must be a positive integer"))
    if n > 1 && !sim.seeded
        sim.seeded = true
        Random.seed!(sim.rng, derived_seed(sim.seed))
        println("Parallel runs: seed $(sim.seed) (simulation.jl)")
    end
    for scn in sim.scenarios
        execute_scenario!(sim, scn; parallel_runs=n)
    end
    post_simulation!(sim)
    return sim
end

"""
    pre_scenario!(sim, scenario)

Seeds the generator for the scenario, draws the scenario variables (and the
typed parameters), the variables of the spaces and of the agents.
"""
function pre_scenario!(sim::Simulation, scn::Scenario)
    sim.active_scenario = scn
    seed_run!(sim, scn.name)
    draw_scenario_vars!(sim, scn)
    draw_space_vars!(sim, scn)
    draw_agent_vars!(sim, scn)
    foreach(f -> f(sim), sim.spec.on_scenario_start)
    return nothing
end

runs_are_independent(scn::Scenario) = scn.reset_each_run || scn.no_of_runs == 1

"""
    execute_scenario!(sim, scenario; parallel_runs=1)

Executes the `no_of_runs` runs of a scenario: [`pre_scenario!`](@ref), then
[`execute_run!`](@ref) for each run, writing the observations after each.
With `parallel_runs > 1`, independent runs (`reset_each_run`, or a single
run) are executed on threads; runs that depend on each other are executed
serially.
"""
function execute_scenario!(sim::Simulation, scn::Scenario; parallel_runs::Int=1)
    pre_scenario!(sim, scn)
    if parallel_runs > 1 && scn.no_of_runs > 1
        if runs_are_independent(scn)
            _parallel_runs!(sim, scn, parallel_runs)
            return nothing
        end
        println("Scenario $(scn.name): the runs depend on each other (reset_each_run false); executed serially (simulation.jl)")
    end
    for r in 0:scn.no_of_runs-1
        execute_run!(sim, scn, r)
        flush_observers!(sim)
    end
    return nothing
end

"""
    execute_run!(sim, scenario, run_nr)

One run: seeds the generators, draws the variables again if
`reset_each_run` (and the spaces' with `reset_spaces_each_run`), then the
schedule executes the run.
"""
function execute_run!(sim::Simulation, scn::Scenario, run_nr::Int)
    sim.active_scenario = scn
    sim.run_nr = run_nr
    seed_run!(sim, scn.name, run_nr)
    if scn.reset_each_run
        scn.reset_spaces_each_run && draw_space_vars!(sim, scn)
        draw_agent_vars!(sim, scn)
    end
    if sim.spec.agent_rng
        for e in keys(sim.names)
            _seed_agent_rng!(sim, e)
        end
    end
    run_schedule!(sim, sim.schedule, scn)
    return nothing
end

function _parallel_runs!(sim::Simulation, scn::Scenario, n::Int)
    Threads.nthreads() == 1 &&
        println("Parallel runs with 1 thread: start Julia with -t $n to use $n cores (simulation.jl)")
    index = findfirst(s -> s === scn, sim.scenarios)
    runs = collect(0:scn.no_of_runs-1)
    results = Vector{Vector{ObsBuffer}}(undef, length(runs))
    jobs = Channel{Int}(length(runs))
    foreach(r -> put!(jobs, r), runs)
    close(jobs)
    workers = map(1:min(n, length(runs))) do _
        Threads.@spawn for r in jobs
            try
                results[r+1] = _run_in_child(sim, index, r)
            catch err
                error("scenario $(scn.name), run $r: $(sprint(showerror, err))")
            end
        end
    end
    foreach(wait, workers)
    foreach(buffers -> flush_observers!(sim, buffers), results)
    return nothing
end

function _run_in_child(sim::Simulation, scenario_index::Int, run_nr::Int)
    child = Simulation(sim.app_dir, sim.spec; config_file=sim.files[1], model_file=sim.files[2],
                       scenarios_file=sim.files[3], clean_run=false, seed=sim.seed,
                       output=sim.output, write_files=false)
    initialize_simulation!(child)
    scn = child.scenarios[scenario_index]
    pre_scenario!(child, scn)
    execute_run!(child, scn, run_nr)
    return observer_buffers(child)
end

"""
    post_simulation!(sim)

Closes the observers and prints the files written.
"""
post_simulation!(sim::Simulation) = close_observers!(sim)

#################################
### Agent by agent (EcoSimpy style)
#################################

"""
    AgentSteps()

A system that calls [`agent_step!`](@ref)`(tag, sim, entity)` for every agent,
in a random order (EcoSimpy's `MixedSchedule`). An agent removed during the
step is skipped.
"""
struct AgentSteps <: AbstractSystem end

function update!(::AgentSteps, sim::Simulation)
    ents = Entity[]
    types = Int32[]
    for (es, infos) in Query(sim.world, (AgentInfo,))
        append!(ents, es)
        append!(types, infos.type)
    end
    order = shuffle(sim.rng, eachindex(ents))
    for i in order
        e = ents[i]
        is_alive(sim.world, e) || continue
        _dispatch_tag(agent_step!, sim.tags, Int(types[i]), sim, e)
        apply_deferred!(sim)
    end
    return nothing
end

@inline _dispatch_tag(f, ::Tuple{}, i, args...) = nothing
@inline _dispatch_tag(f, tags::Tuple, i, args...) =
    i == 1 ? f(first(tags), args...) : _dispatch_tag(f, Base.tail(tags), i - 1, args...)
