# Events of the simulation, built on Ark's event system (`Event`,
# `EventRegistry`, `emit_event!`, `Observer`).
#
# The moments of a run are Ark custom events, emitted in the world of the
# simulation for the zero entity (or for an agent):
#
#   OnRunStart     start of a run (after start_run!, initialize! and on_run_start!)
#   OnStep         start of a step (sim_time and current_step already set)
#   OnTick         the systems (the schedule registers the Ark observer that runs them)
#   OnSpacesTick   the spaces (idem)
#   OnSample       the observation (each SimObserver of observer.jl is an Ark
#                  observer of this event)
#   OnRunEnd       end of a run
#   OnSimEvent     a scheduled action (schedule_at!, every!) was executed;
#                  emitted for its agent, so Ark observers can filter it with
#                  `with`/`without`
#
# A model reacts to them with Ark observers: `on_event!(spec, OnRunEnd) do sim, e ... end`
# (registered in every world, also of parallel runs) or
# `observe!(sim.world, OnSample) do e ... end`. New event types come from the
# same registry: `const OnDefault = sim_event_type!(:OnDefault)`.
#
# The discrete events of an EventSchedule are `SimEvent`s: an Ark `Event`
# emitted at a time, with a priority, optionally preceded by an action.

"Supertype of `Simulation` (lets events, schedules and observers refer to it)."
abstract type AbstractSimulation end

#################################
### Ark event types
#################################

"""
    SIM_EVENTS

The `EventRegistry` of the simulation's events. Custom event types of
models must come from it ([`sim_event_type!`](@ref)), so their ids do not
collide with the built-in ones.
"""
const SIM_EVENTS = EventRegistry()

"Ark event: start of a run."
const OnRunStart = new_event_type!(SIM_EVENTS, :OnRunStart)
"Ark event: start of a step."
const OnStep = new_event_type!(SIM_EVENTS, :OnStep)
"Ark event: the systems' tick."
const OnTick = new_event_type!(SIM_EVENTS, :OnTick)
"Ark event: the spaces' tick."
const OnSpacesTick = new_event_type!(SIM_EVENTS, :OnSpacesTick)
"Ark event: observation of agents and spaces."
const OnSample = new_event_type!(SIM_EVENTS, :OnSample)
"Ark event: end of a run."
const OnRunEnd = new_event_type!(SIM_EVENTS, :OnRunEnd)
"Ark event: a scheduled action was executed (emitted for its agent)."
const OnSimEvent = new_event_type!(SIM_EVENTS, :OnSimEvent)

"""
    sim_event_type!(name::Symbol) -> Event

Creates a custom Ark `Event` in [`SIM_EVENTS`](@ref). Store it in a global
constant; schedule it with [`schedule_at!`](@ref) or emit it with
`emit_event!(sim.world, event, entity)`.
"""
sim_event_type!(name::Symbol) = new_event_type!(SIM_EVENTS, name)

"Name of an Ark event type."
event_name(ev::Event) = getfield(ev, :_symbol)

"Emits an Ark event in the world of the simulation (for the zero entity by default)."
emit!(sim::AbstractSimulation, event::Event, entity::Entity=zero_entity) =
    emit_event!(sim.world, event, entity)

#################################
### Ark observers of the model
#################################

"""
    on_event!(f, spec, event, components=(); with=(), without=(), exclusive=false)

Registers, in the world of each simulation of `spec` (also those of
parallel runs), an Ark `Observer` of `event` that calls `f(sim, entity)`.
`components`, `with`, `without` and `exclusive` are those of Ark's
`observe!`.
"""
function on_event!(f, spec::ModelSpec, event::Event, components::Tuple=();
                   with::Tuple=(), without::Tuple=(), exclusive::Bool=false)
    push!(spec.observers, (f=f, event=event, components=components, with=with,
                           without=without, exclusive=exclusive))
    return spec
end

"Creates (and registers) an Ark observer of the simulation's world that calls `f(entity)`."
ark_observer!(f, sim::AbstractSimulation, event::Event, components::Tuple=(); kwargs...) =
    Ark.observe!(e -> (f(e); nothing), sim.world, event, components; kwargs...)

function register_spec_observers!(sim::AbstractSimulation)
    for o in sim.spec.observers
        f = o.f
        push!(sim.ark_observers,
              ark_observer!(e -> f(sim, e), sim, o.event, o.components;
                            with=o.with, without=o.without, exclusive=o.exclusive))
    end
    return nothing
end

#################################
### Scheduled events
#################################

"""
    SimEvent

A scheduled event: at `time`, `action(sim)` (if any), then the Ark `event`
is emitted for `agent` (`OnSimEvent` by default). Events with the same time
run by `priority` (lower first), then by `key` (0 with fifo, random with
tie_break "random"), then by scheduling order. An event with an `agent` that
is no longer alive is skipped.
"""
mutable struct SimEvent
    time::Float64
    priority::Int
    key::UInt64
    seq::Int
    action::Any
    event::Event
    agent::Entity
    tag::Symbol
    cancelled::Bool
end

Base.isless(a::SimEvent, b::SimEvent) =
    (a.time, a.priority, a.key, a.seq) < (b.time, b.priority, b.key, b.seq)

Base.show(io::IO, ev::SimEvent) =
    print(io, "SimEvent(", ev.time, ", :", event_name(ev.event), ", priority=", ev.priority,
          ", tag=:", ev.tag, ev.cancelled ? ", cancelled" : "", ")")

"Cancels an event: it will not run."
cancel!(ev::SimEvent) = (ev.cancelled = true; ev)

"Executes an event: its action, then the emission of its Ark event."
function fire!(sim::AbstractSimulation, ev::SimEvent)
    ev.action === nothing || ev.action(sim)
    a = ev.agent
    (is_zero(a) || is_alive(sim.world, a)) && emit_event!(sim.world, ev.event, a)
    return nothing
end

# binary min-heap of events
function _heap_push!(h::Vector{SimEvent}, ev::SimEvent)
    push!(h, ev)
    i = length(h)
    while i > 1
        p = i >> 1
        isless(h[i], h[p]) || break
        h[i], h[p] = h[p], h[i]
        i = p
    end
    return h
end

function _heap_pop!(h::Vector{SimEvent})
    top = h[1]
    last = pop!(h)
    if !isempty(h)
        h[1] = last
        i, n = 1, length(h)
        while true
            l, r, m = 2i, 2i + 1, i
            l <= n && isless(h[l], h[m]) && (m = l)
            r <= n && isless(h[r], h[m]) && (m = r)
            m == i && break
            h[i], h[m] = h[m], h[i]
            i = m
        end
    end
    return top
end

#################################
### Scheduling (EventSchedule)
#################################

"""
    schedule_at!(sim, time, action; priority=0, agent=zero_entity, tag=:event, event=OnSimEvent) -> SimEvent
    schedule_at!(sim, time, event::Event; priority=0, agent=zero_entity, tag=<event name>) -> SimEvent

Schedules `action(sim)` at `time`, followed by the emission of the Ark
`event` for `agent`; or only the emission of `event` (`EventSchedule`). An
event of an `agent` that has been removed is skipped.
"""
function schedule_at!(sim::AbstractSimulation, time::Real, action; priority::Integer=0,
                      agent::Entity=zero_entity, tag::Symbol=:event, event::Event=OnSimEvent)
    s = sim.schedule
    s isa EventSchedule || throw(ArgumentError("schedule_at! needs an EventSchedule"))
    time < s.now && throw(ArgumentError("event time $time is before now ($(s.now))"))
    s.seq += 1
    key = s.random_ties ? rand(sim.rng, UInt64) : UInt64(0)
    ev = SimEvent(Float64(time), Int(priority), key, s.seq, action, event, agent, tag, false)
    _heap_push!(s.heap, ev)
    return ev
end

schedule_at!(sim::AbstractSimulation, time::Real, event::Event; tag::Symbol=event_name(event), kwargs...) =
    schedule_at!(sim, time, nothing; event=event, tag=tag, kwargs...)

"`schedule_at!` at `sim_time(sim) + delay`."
schedule_in!(sim::AbstractSimulation, delay::Real, action; kwargs...) =
    schedule_at!(sim, sim_time(sim) + delay, action; kwargs...)

"""
    every!(action, sim; priority=0, start=sim_time(sim), period=1.0, agent=zero_entity, tag=:periodic, event=OnSimEvent)
    every!(event::Event, sim; ...)

Schedules `action(sim)` (and the emission of `event`) at `start` and again
every `period` until the end of the run: a *phase* of a periodic model (the
events of the same time run by priority; with tie_break "random", the
phases of the same priority run in random order).
"""
function every!(action, sim::AbstractSimulation; priority::Integer=0, start::Real=sim_time(sim),
                period::Real=1.0, agent::Entity=zero_entity, tag::Symbol=:periodic,
                event::Event=OnSimEvent)
    function periodic(sim)
        action === nothing || action(sim)
        next = sim_time(sim) + period
        next < sim.schedule.horizon &&
            schedule_at!(sim, next, periodic; priority=priority, agent=agent, tag=tag, event=event)
    end
    return schedule_at!(sim, start, periodic; priority=priority, agent=agent, tag=tag, event=event)
end

every!(event::Event, sim::AbstractSimulation; tag::Symbol=event_name(event), kwargs...) =
    every!(nothing, sim; event=event, tag=tag, kwargs...)

"Pending events (of an agent / with a tag), in order of execution."
function pending(sim::AbstractSimulation; agent=nothing, tag=nothing)
    evs = sort(filter(ev -> !ev.cancelled, sim.schedule.heap))
    agent === nothing || filter!(ev -> ev.agent == agent, evs)
    tag === nothing || filter!(ev -> ev.tag == tag, evs)
    return evs
end

"Cancels the pending events of an agent; returns how many."
function cancel_agent_events!(sim::AbstractSimulation, e::Entity)
    n = 0
    for ev in sim.schedule.heap
        if ev.agent == e && !ev.cancelled
            ev.cancelled = true
            n += 1
        end
    end
    return n
end
