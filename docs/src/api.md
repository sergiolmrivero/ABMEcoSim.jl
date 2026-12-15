# API

ABMEcoSim also re-exports every name of Ark.jl (`World`, `Entity`, `Query`,
`get_components`, `set_components!`, `new_entity!`, `Event`, `Observer`, …).
They are documented in
[Ark.jl's API reference](https://ark-ecs.github.io/Ark.jl/stable/).

```@docs
ABMEcoSim
```

## Model definition

```@docs
ModelSpec
AbstractSpace
AbstractSystem
agent_type!
space_type!
system!
params_type!
components!
bind!
Binding
on_run_start!
on_run_end!
on_scenario_start!
on_event!
AgentInfo
RoleOf
AgentRNG
```

## Hooks of models

```@docs
initialize!
update!
finalize!
start_run!
agent_step!
observe_value
set_space_var!
```

## Simulation

```@docs
AbstractSimulation
Simulation
Scenario
initialize_simulation!
run_simulation!
execute_simulation!
pre_scenario!
execute_scenario!
execute_run!
post_simulation!
seed_run!
observe!(::ABMEcoSim.AbstractSimulation)
```

## Access during a run

```@docs
param
params
space
members
agent_name
agent_type_name
agent_type_index
agent_role
role_entity
agent_rng
agents_of
no_of_agents
sim_time
current_step
```

## Structural changes

```@docs
defer!
create_agent!
kill_agent!
enter_space!
exit_space!
```

## Events, schedules and observers

```@docs
SIM_EVENTS
sim_event_type!
event_name
emit!
OnRunStart
OnStep
OnTick
OnSpacesTick
OnSample
OnRunEnd
OnSimEvent
AbstractSchedule
SystemSchedule
EventSchedule
SimEvent
AgentSteps
schedule_at!
schedule_in!
every!
cancel!
pending
cancel_agent_events!
SimObserver
ABMEcoSim.register!(::SimObserver, ::ABMEcoSim.AbstractSimulation)
flush!
close_observer!
```

## Files and variables

```@docs
read_observations
make_config_json
normalize_model_defs
normalize_scenarios_defs
DEFAULT_ROLE
EntityVar
generate_value
draw
parse_dist_expression
DISTRIBUTIONS
```

## Utilities

```@docs
setfields
setfield
component
modify!
derived_seed
sample_without_replacement
weighted_index
```
