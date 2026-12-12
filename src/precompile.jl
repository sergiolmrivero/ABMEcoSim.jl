# Precompilation workload: a small simulation (the simple_economy example)
# run while the package is precompiled, so that the code of the library
# (reading the JSON files, building the Ark world, schedules, observers and
# the Parquet/CSV writers) is compiled once and stored in the package image.
# Models that do `using ABMEcoSim` then start without recompiling it.
#
# The model types live in a submodule so that they are not part of the API.

module _Workload

using ..ABMEcoSim
using ..ABMEcoSim: Query
using PrecompileTools: @setup_workload, @compile_workload

struct Household end
struct Wages
    reservation_wage::Float64
    wage::Float64
end
mutable struct CGMarket <: AbstractSpace
    market_type::String
    n_agents::Float64
    CGMarket() = new("random", 0.0)
end
struct UpdateWages <: AbstractSystem end
function ABMEcoSim.update!(::UpdateWages, sim)
    for (es, w) in Query(sim.world, (Wages,); with=(Household,))
        @inbounds for i in eachindex(es)
            w.reservation_wage[i] = max(w.reservation_wage[i] * (1 - 0.01 * rand(sim.rng)), 1.0)
        end
    end
end
ABMEcoSim.update!(m::CGMarket, sim) = (m.n_agents = length(members(sim, "CG_Market")); nothing)

const MODEL_JSON = """
{"simulation_name": "workload", "model_name": "workload",
 "schedule": [{"schedule_type": "MixedSchedule", "schedule_name": "S"}],
 "spaces": [{"space_type": "CGMarket", "space_name": "CG_Market",
             "space_variables": {"market_type": "random"}}],
 "agents": [{"agent_type": "Household", "agent_prefix": "HH", "agent_spaces": ["CG_Market"],
             "no_of_agents": 5, "has_observer": true}]}
"""

const SCENARIOS_JSON = """
{"scenarios": [{"scenario_type": "Scenario", "scenario_name": "S1",
  "scenario_parameters": [
    {"parameter_name": "no_of_runs", "parameter_value": 2},
    {"parameter_name": "reset_each_run", "parameter_value": true},
    {"parameter_name": "no_of_steps", "parameter_value": 5}],
  "scenario_variables": [{"var_name": "gdp", "var_init_value": 1.0, "var_type": "float"}],
  "agents_init": {"Household": [
    {"var_name": "reservation_wage", "var_type": "stochastic",
     "var_dist": "np.random.uniform(5.0, 15.0)", "var_value": 10.0, "observed": true},
    {"var_name": "wage", "var_type": "sharp", "var_dist": "None",
     "var_value": 0.0, "observed": true}]}}]}
"""

@setup_workload begin
    dir = mktempdir()
    mkpath(joinpath(dir, "models"))
    mkpath(joinpath(dir, "scenarios"))
    write(joinpath(dir, "models", "model.json"), MODEL_JSON)
    write(joinpath(dir, "scenarios", "scenarios.json"), SCENARIOS_JSON)
    @compile_workload begin
        redirect_stdout(devnull) do
            make_config_json(dir)
            for output in (:parquet, :csv)
                spec = ModelSpec()
                agent_type!(spec, Household, Wages(0.0, 0.0))
                space_type!(spec, CGMarket)
                system!(spec, UpdateWages())
                sim = Simulation(dir, spec; seed=1, output=output)
                execute_simulation!(sim)
            end
            for f in readdir(joinpath(dir, "runs"); join=true)
                endswith(f, ".parquet") && read_observations(f)
            end
        end
    end
    rm(dir; recursive=true, force=true)
end

end # module _Workload
