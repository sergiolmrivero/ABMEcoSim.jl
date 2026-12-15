# Concepts

ABMEcoSim keeps EcoSimpy's structure (applications, scenarios, runs, spaces,
observers, schedules). Agents and their behaviour are written the
[Ark.jl](https://github.com/ark-ecs/Ark.jl) way: entities, components and
systems. ABMEcoSim re-exports all of Ark (`World`, `Query`, `Entity`,
`get_components`, `Event`, `Observer`, …). For those names, see
[Ark.jl's documentation](https://ark-ecs.github.io/Ark.jl/stable/).

## Agents are Ark entities

An agent type is declared with [`agent_type!`](@ref)`(spec, Tag, components...)`:

- `Tag` is an empty struct (`struct Household end`): an Ark *tag* component.
  Every agent of the type has it, so `Query(world, (...); with=(Household,))`
  selects them.
- `components` are prototype values (`Wages(0.0, 0.0)`). Each agent gets a
  copy. A component that holds mutable containers gets a deep copy.

The framework also gives each agent these components:

- [`AgentInfo`](@ref): the index of its agent type, its population and its
  number.
- [`RoleOf`](@ref): an Ark relation to the entity of its role (`agent_role`).
  [`agents_of`](@ref)`(sim, Tag, role)` and [`role_entity`](@ref) use it.
- [`AgentRNG`](@ref): a random generator per agent, with
  `ModelSpec(agent_rng = true)`. Its stream depends only on the seed, the
  agent, the scenario and the run.

Immutable components with fields are stored as `StructArray`s, so in a query
`w.reservation_wage[i] = x` writes one field in place. Outside a query, use
[`modify!`](@ref) or [`setfields`](@ref) with `set_components!`. The
`storage` keyword of [`ModelSpec`](@ref) changes the storage per component.

Agents are named `<agent_prefix>_<n>` ([`agent_name`](@ref)). The variables
of `scenarios.json` are matched to component fields by name, or through
[`bind!`](@ref) (see [File format](@ref variables)).

## Systems

A system is a subtype of [`AbstractSystem`](@ref) added with
[`system!`](@ref). It is written as methods:

| Method | When |
|---|---|
| [`initialize!`](@ref)`(system, sim)` | start of each run |
| [`update!`](@ref)`(system, sim)` | each step, in the order of `system!` |
| [`finalize!`](@ref)`(system, sim)` | end of each run |

A system usually loops over an Ark `Query`:

```julia
struct Grow <: AbstractSystem end
function ABMEcoSim.update!(::Grow, sim)
    for (es, p) in Query(sim.world, (Production,); with=(Firm,))
        for i in eachindex(es)
            p.output[i] *= 1.01
        end
    end
end
```

Models written agent by agent, like EcoSimpy's `step()`, use the
[`AgentSteps`](@ref) system. It calls [`agent_step!`](@ref)`(tag, sim, entity)`
for every agent, in random order.

## Spaces

A space is a mutable subtype of [`AbstractSpace`](@ref) with a zero-argument
constructor, declared with [`space_type!`](@ref). One object is created per
entry of `spaces` in `model.json`. Its fields are set from `spaces_init`, and
it is also an Ark resource of the world. Its methods are
[`start_run!`](@ref) (start of each run), [`update!`](@ref) (each step,
after the systems, spaces in random order), [`set_space_var!`](@ref) and
[`observe_value`](@ref).

[`space`](@ref)`(sim, name, T)` returns the space, and
[`members`](@ref)`(sim, name)` its agents (from `agent_spaces`,
[`enter_space!`](@ref) and [`exit_space!`](@ref)).

## Parameters

[`param`](@ref)`(sim, name)` reads a scenario parameter or variable. In hot
loops, declare a struct with [`params_type!`](@ref): at the start of each
scenario it is built from the values with the names of its fields, and stored
as an Ark resource. [`params`](@ref)`(sim, T)` returns it.

## Life cycle of a simulation

1. `Simulation(app, spec)` reads the files and builds the Ark world.
2. [`initialize_simulation!`](@ref) creates the schedule, the scenarios, the
   spaces and the agents (with the variables of the first scenario), and the
   observers.
3. [`run_simulation!`](@ref) runs each scenario:
   - [`pre_scenario!`](@ref) seeds the generator and draws the scenario,
     space and agent variables. Then the [`on_scenario_start!`](@ref) hooks
     run.
   - Each run ([`execute_run!`](@ref)) draws the variables again if
     `reset_each_run`. Then the schedule runs:
     - Start of the run: `start_run!` of the spaces, `initialize!` of the
       systems, the [`on_run_start!`](@ref) hooks, then the event `OnRunStart`.
     - Each step: `OnStep`, `OnTick` (the systems), `OnSpacesTick` (the
       spaces), then `OnSample` (the observers record).
     - End of the run: `finalize!` of the systems, the [`on_run_end!`](@ref)
       hooks, then the event `OnRunEnd`.
   - The observations of the run are written.
4. [`post_simulation!`](@ref) closes the files.

[`execute_simulation!`](@ref) is steps 2 to 4.

## Schedules

The last `schedule` entry of `model.json` chooses the schedule:

- [`SystemSchedule`](@ref) (`"SystemSchedule"` or `"MixedSchedule"`): fixed
  steps, as in the life cycle above.
- [`EventSchedule`](@ref): a discrete event simulator. Events are scheduled
  with [`schedule_at!`](@ref), [`schedule_in!`](@ref) and [`every!`](@ref).
  Each event has an action, an Ark event, or both. Events of the same time
  run by priority (lower first), then in scheduling order (`tie_break:
  "fifo"`) or in random order (`"random"`). With `ticks: true`, each step
  also has `OnTick` at priority 0 and `OnSpacesTick` at priority 100. With
  `sampling: true`, the observers record after every other event of the
  step. An event of an agent that has been removed is skipped.

## Events and observers

The moments of a run are Ark events of the registry [`SIM_EVENTS`](@ref):
[`OnRunStart`](@ref), [`OnStep`](@ref), [`OnTick`](@ref),
[`OnSpacesTick`](@ref), [`OnSample`](@ref), [`OnRunEnd`](@ref) and
[`OnSimEvent`](@ref) (a scheduled action, emitted for its agent). A model
reacts to them with Ark observers:

```julia
on_event!(spec, OnRunEnd) do sim, e
    println("run ", sim.run_nr, " done")
end
```

[`on_event!`](@ref) registers the observer in every world, including those of
parallel runs. It accepts Ark's `with`/`without` filters. New event types come
from [`sim_event_type!`](@ref).

The output tables are written by [`SimObserver`](@ref)s. There is one per
agent type and role, and one per space, with `has_observer`. Each one is an
Ark observer of `OnSample`. Rows are buffered during a run and written at its
end.

## Structural changes

The Ark world is locked while a query runs. To create or remove agents from
inside a system, use [`defer!`](@ref)`(f, sim)`: `f(sim)` runs after the
current system or event. [`create_agent!`](@ref) creates an agent of a
population with the variables of the running scenario.
[`kill_agent!`](@ref) removes one from the world and its spaces, deferring
itself when the world is locked.

## Seeds and parallel runs

With a seed (the `seed` keyword or `simulation_parameters`), every scenario
and run reseeds `sim.rng` from the seed, the scenario name and the run number
([`seed_run!`](@ref), [`derived_seed`](@ref)). A run therefore draws the same
numbers whatever ran before it. [`run_simulation!`](@ref)`(sim; parallel_runs = n)`
executes independent runs (`reset_each_run`, or a single run) on `n` threads.
Each thread has its own `Simulation` and world, and the files are identical
to a serial execution with the same seed. Start Julia with `-t n`.
