"""
    ABMEcoSim

Agent-based simulation with the API of EcoSimpy (application files
`config.json`, `model.json`, `scenarios.json`; scenarios, runs, spaces,
observers and schedules) on top of the archetype-based Entity Component
System [Ark.jl](https://github.com/ark-ecs/Ark.jl): agents are Ark entities,
their state is in components, the agent types are tag components and the
behavior is written as systems over queries.
"""
module ABMEcoSim

using Ark
using Dates
using Distributions: Normal, LogNormal, Exponential, Beta, Gamma, TriangularDist,
                     Binomial, Poisson, Multinomial
using JSON
using Parquet2
using Random
using Tables

# Ark is re-exported, with its `Event` and `Observer`: the events of the
# simulation are Ark events (event.jl) and its observers are Ark observers
# (observer.jl).
for name in names(Ark)
    name == :Ark && continue
    @eval export $name
end

include("utils.jl")
include("config.jl")
include("variables.jl")
include("spec.jl")
include("event.jl")
include("schedule.jl")
include("observer.jl")
include("simulation.jl")

# model definition
export ModelSpec, AbstractSpace, AbstractSystem, AgentInfo, RoleOf, AgentRNG, Binding
export agent_type!, space_type!, system!, params_type!, components!, bind!
export on_run_start!, on_run_end!, on_scenario_start!, on_event!
# hooks of models
export initialize!, update!, finalize!, start_run!, agent_step!, observe_value, set_space_var!
# simulation
export AbstractSimulation, Simulation, Scenario, initialize_simulation!, run_simulation!, execute_simulation!
export pre_scenario!, execute_scenario!, execute_run!, post_simulation!, seed_run!, observe!
export param, params, space, members, agent_name, agent_type_name, agent_type_index, agent_role
export role_entity, agent_rng, agents_of, no_of_agents, sim_time, current_step
export defer!, create_agent!, kill_agent!, enter_space!, exit_space!
# events (Ark events), schedules and observers (Ark observers)
export SIM_EVENTS, sim_event_type!, event_name, emit!
export OnRunStart, OnStep, OnTick, OnSpacesTick, OnSample, OnRunEnd, OnSimEvent
export AbstractSchedule, SystemSchedule, EventSchedule, SimEvent, AgentSteps
export schedule_at!, schedule_in!, every!, cancel!, pending, cancel_agent_events!
export SimObserver, flush!, close_observer!
# files, variables, utilities
export read_observations, make_config_json, normalize_model_defs, normalize_scenarios_defs, DEFAULT_ROLE
export EntityVar, generate_value, draw, parse_dist_expression, DISTRIBUTIONS
export setfields, setfield, component, modify!, derived_seed
export sample_without_replacement, weighted_index

include("precompile.jl")

end # module
