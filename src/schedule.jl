# Schedules: how the time of a run advances. Both emit the Ark events of
# event.jl; the systems and the spaces are executed by Ark observers of
# OnTick and OnSpacesTick (registered by `register_schedule_observers!`) and
# the observation by the observers of OnSample (observer.jl).
#
#   SystemSchedule  at each step: OnStep, OnTick (the systems, in order),
#                   OnSpacesTick (the spaces, random order), OnSample. It
#                   stands for EcoSimpy's MixedSchedule; models written agent
#                   by agent use the AgentSteps system (agents in random order).
#   EventSchedule   discrete events (SimEvent) in a priority queue, ordered by
#                   time, priority and then scheduling order (fifo) or a random
#                   key (tie_break "random"); optional ticks (OnTick at
#                   priority 0, OnSpacesTick at 100) and sampling (OnSample at
#                   each step, after every other event of that time).

"""
    AbstractSchedule

Supertype of the schedules, which advance the time of a run:
[`SystemSchedule`](@ref) (fixed steps) and [`EventSchedule`](@ref) (discrete
events). The schedule is chosen by `schedule_type` in `model.json` and is
`sim.schedule` during the simulation.
"""
abstract type AbstractSchedule end

"""
    SystemSchedule()

At each step: `update!(system, sim)` of the systems of the spec (in order),
then `update!(space, sim)` of the spaces (random order), then the observers
(the Ark events OnStep, OnTick, OnSpacesTick and OnSample).
`model.json` may name it `"SystemSchedule"` or `"MixedSchedule"`.
"""
mutable struct SystemSchedule <: AbstractSchedule
    step::Int
    now::Float64
end
SystemSchedule(; kwargs...) = SystemSchedule(0, 0.0)

"""
    EventSchedule(; ticks=true, sampling=true, tie_break="fifo")

A discrete event simulator (EcoSimpy's `EventSchedule`). Schedule events with
[`schedule_at!`](@ref), [`schedule_in!`](@ref) and [`every!`](@ref).
"""
mutable struct EventSchedule <: AbstractSchedule
    ticks::Bool
    sampling::Bool
    random_ties::Bool
    now::Float64
    step::Int
    horizon::Float64
    heap::Vector{SimEvent}
    seq::Int
    running::Bool
    current::Union{Nothing,SimEvent}
end

function EventSchedule(; ticks=true, sampling=true, tie_break="fifo", kwargs...)
    tie_break in ("fifo", "random") || throw(ArgumentError("tie_break must be \"fifo\" or \"random\""))
    for k in keys(kwargs)
        k in (:execution, :max_workers, :min_parallel_batch, :check_parallel, :check_mode) ||
            println("EventSchedule: parameter $k ignored (schedule.jl)")
    end
    return EventSchedule(ticks == true, sampling == true, tie_break == "random",
                         0.0, 0, Inf, SimEvent[], 0, false, nothing)
end

const SCHEDULE_TYPES = Dict{String,Any}(
    "EventSchedule" => EventSchedule,
    "SystemSchedule" => SystemSchedule,
    "MixedSchedule" => SystemSchedule,
)

function create_schedule(defs::AbstractDict)
    isempty(defs) && return SystemSchedule()
    def = collect(values(defs))[end]          # the last one, as EcoSimpy
    stype = get(def, "schedule_type", "SystemSchedule")
    haskey(SCHEDULE_TYPES, stype) || throw(ArgumentError("unknown schedule_type $stype"))
    kwargs = Dict(Symbol(k) => v for (k, v) in def if !(k in ("schedule_type", "schedule_name")))
    return SCHEDULE_TYPES[stype](; kwargs...)
end

#################################
### Ark observers of the schedule
#################################

"""
    register_schedule_observers!(sim)

Registers in the world of the simulation the Ark observers that execute
the systems (OnTick) and the spaces (OnSpacesTick).
"""
function register_schedule_observers!(sim::AbstractSimulation)
    push!(sim.ark_observers,
          ark_observer!(_ -> _tick!(sim), sim, OnTick),
          ark_observer!(_ -> _update_spaces!(sim), sim, OnSpacesTick))
    return nothing
end

function _tick!(sim::AbstractSimulation)
    for sys in sim.spec.systems
        update!(sys, sim)
        apply_deferred!(sim)
    end
end

function _update_spaces!(sim::AbstractSimulation)
    for obj in shuffle(sim.rng, collect(values(sim.spaces)))
        update!(obj, sim)
        apply_deferred!(sim)
    end
end

#################################
### Execution of a run
#################################

_wall_time!(sim) = (sim.wall_time = Dates.format(Dates.now(), "yyyy-mm-ddTHH:MM"))

function _tick_times(scn)
    times = Float64[]
    k = 0
    while k * scn.step_interval < scn.no_of_steps
        push!(times, k * scn.step_interval)
        k += 1
    end
    return times
end

_step_of(scn, k::Int, t::Float64) = scn.step_unit == "step" ? Int(t) : k

function _start_run!(sim::AbstractSimulation)
    _wall_time!(sim)
    foreach(obj -> start_run!(obj, sim), values(sim.spaces))
    foreach(sys -> initialize!(sys, sim), sim.spec.systems)
    foreach(f -> f(sim), sim.spec.on_run_start)
    apply_deferred!(sim)
    emit!(sim, OnRunStart)
    apply_deferred!(sim)
end

function _end_run!(sim::AbstractSimulation)
    foreach(sys -> finalize!(sys, sim), sim.spec.systems)
    foreach(f -> f(sim), sim.spec.on_run_end)
    apply_deferred!(sim)
    emit!(sim, OnRunEnd)
    apply_deferred!(sim)
end

function run_schedule!(sim::AbstractSimulation, s::SystemSchedule, scn)
    s.step, s.now = 0, 0.0
    _start_run!(sim)
    for (k, t) in enumerate(_tick_times(scn))
        s.now = t
        s.step = _step_of(scn, k - 1, t)
        _wall_time!(sim)
        emit!(sim, OnStep)
        emit!(sim, OnTick)
        emit!(sim, OnSpacesTick)
        emit!(sim, OnSample)
        apply_deferred!(sim)
    end
    _end_run!(sim)
    return nothing
end

const SAMPLING_PRIORITY = typemax(Int)

function run_schedule!(sim::AbstractSimulation, s::EventSchedule, scn)
    s.now, s.step, s.horizon = 0.0, 0, scn.no_of_steps
    times = _tick_times(scn)
    for (k, t) in enumerate(times)
        step = _step_of(scn, k - 1, t)
        set_step = sim -> (sim.schedule.step = step; _wall_time!(sim))
        schedule_at!(sim, t, set_step; priority=typemin(Int), tag=:step, event=OnStep)
        if s.ticks
            schedule_at!(sim, t, OnTick; priority=0, tag=:agents_tick)
            schedule_at!(sim, t, OnSpacesTick; priority=100, tag=:spaces_tick)
        end
        s.sampling && schedule_at!(sim, t, OnSample; priority=SAMPLING_PRIORITY, tag=:sampling)
    end
    s.running = true
    _start_run!(sim)
    while !isempty(s.heap) && s.heap[1].time < s.horizon
        ev = _heap_pop!(s.heap)
        ev.cancelled && continue
        !is_zero(ev.agent) && !is_alive(sim.world, ev.agent) && continue
        s.now = ev.time
        s.current = ev
        fire!(sim, ev)
        apply_deferred!(sim)
    end
    s.current = nothing
    _end_run!(sim)
    empty!(s.heap)                  # events left after the horizon are discarded
    s.running = false
    s.now = 0.0
    return nothing
end
