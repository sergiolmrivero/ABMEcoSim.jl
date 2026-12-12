# ABMEcoSim.jl

[![ABMEcoSim.jl](https://img.shields.io/badge/ABMEcoSim.jl-0.1.0-9558B2?logo=julia&logoColor=white)](Project.toml)
![Julia](https://img.shields.io/badge/julia-%3E%3D1.10-9558B2?logo=julia&logoColor=white)
![Status](https://img.shields.io/badge/status-alpha-orange)

**Libraries:**
[![Ark.jl](https://img.shields.io/badge/Ark.jl-0.5-4063D8?logo=julia&logoColor=white)](https://github.com/ark-ecs/Ark.jl)
[![Distributions.jl](https://img.shields.io/badge/Distributions.jl-0.25-389826?logo=julia&logoColor=white)](https://github.com/JuliaStats/Distributions.jl)
[![JSON.jl](https://img.shields.io/badge/JSON.jl-1-CB3C33?logo=julia&logoColor=white)](https://github.com/JuliaIO/JSON.jl)
[![Parquet2.jl](https://img.shields.io/badge/Parquet2.jl-0.2-50ABF1?logo=apacheparquet&logoColor=white)](https://gitlab.com/ExpandingMan/Parquet2.jl)
[![Tables.jl](https://img.shields.io/badge/Tables.jl-1-9558B2?logo=julia&logoColor=white)](https://github.com/JuliaData/Tables.jl)

ABMEcoSim.jl runs [EcoSimpy](https://github.com/sergiolmrivero/EcoSimpy) models in Julia, using the
archetype-based ECS [Ark.jl](https://github.com/ark-ecs/Ark.jl) as the agent
engine. It reads the same `config.json`, `models/model.json` and
`scenarios/*.json` files as EcoSimpy and writes the same observer tables, in
Parquet by default.

## Install

```julia
julia> ]
pkg> add https://github.com/sergiolmrivero/ABMEcoSim.jl
```

Once ABMEcoSim is in the General registry, `pkg> add ABMEcoSim` is enough. For
development, `pkg> dev /path/to/ABMEcoSim.jl` uses a local copy.

Requires Julia 1.10+. Dependencies: Ark 0.5, Distributions, JSON, Parquet2, PrecompileTools, Tables.

A model uses ABMEcoSim as a library: add it to the model's environment
(`pkg> add ABMEcoSim`, or `[sources] ABMEcoSim = {url = "https://github.com/sergiolmrivero/ABMEcoSim.jl"}` or
`{path = "../../ABMEcoSim.jl"}` in its `Project.toml`) and
`using ABMEcoSim`. When the package is precompiled, a small simulation is run
([src/precompile.jl](src/precompile.jl)) so that the library code is compiled
once and cached; the first simulation of a model then starts without
recompiling ABMEcoSim.

## A model in a few lines

Agent types are tag components plus state components; behaviour lives in
systems that loop over queries; spaces are plain Julia objects.

```julia
using ABMEcoSim

struct Household end                       # agent type (tag)
struct Wages                               # state; field names = JSON var names
    reservation_wage::Float64
    wage::Float64
end

mutable struct CGMarket <: AbstractSpace   # space_type "CGMarket" in model.json
    n_agents::Float64
    CGMarket() = new(0.0)
end
ABMEcoSim.update!(m::CGMarket, sim) = (m.n_agents = length(members(sim, "CG_Market")); nothing)

struct UpdateWages <: AbstractSystem end
function ABMEcoSim.update!(::UpdateWages, sim)
    for (es, w) in Query(sim.world, (Wages,); with=(Household,))
        for i in eachindex(es)
            w.reservation_wage[i] *= 1 - 0.01 * rand(sim.rng)
        end
    end
end

spec = ModelSpec()
agent_type!(spec, Household, Wages(0.0, 0.0))
space_type!(spec, CGMarket)
system!(spec, UpdateWages())

make_config_json("path/to/app")             # like EcoSimpy's make_config_json
sim = Simulation("path/to/app", spec; seed=1)
execute_simulation!(sim)                     # writes runs/*.parquet

t = read_observations(first(filter(endswith(".parquet"), readdir("path/to/app/runs"; join=true))))
```

Main pieces of the API:

| Function | Purpose |
|---|---|
| `agent_type!`, `space_type!`, `system!`, `params_type!` | Declare the model |
| `bind!` | Map a JSON variable to a component field or a getter |
| `on_run_start!`, `on_run_end!`, `on_scenario_start!` | Hooks |
| `param`, `space`, `members`, `agents_of`, `agent_rng` | Access during the run |
| `defer!`, `create_agent!`, `kill_agent!` | Structural changes (applied after queries) |
| `schedule_at!`, `schedule_in!`, `every!`, `cancel!` | `EventSchedule` (an action and/or an Ark `Event` at a time) |
| `on_event!`, `sim_event_type!`, `observe!(sim.world, event)` | Ark observers of the simulation events (`OnRunStart`, `OnStep`, `OnTick`, `OnSpacesTick`, `OnSample`, `OnRunEnd`, `OnSimEvent`, custom) |
| `run_simulation!(sim; parallel_runs=n)` | Parallel runs on threads (`julia -t n`) |
| `Simulation(...; output=:csv)` | CSV output instead of Parquet |

## Tests

```sh
julia --project=. -t 2 -e 'using Pkg; Pkg.test()'
```

## Example: K+S

[K_S](https://github.com/sergiolmrivero/K_S) is a port of the *Schumpeter meeting
Keynes* model of [ecosimpy-K_S](https://github.com/sergiolmrivero/ecosimpy-K_S),
the EcoSimpy implementation, using its JSON files unchanged.

## License

GPL-3.0, like EcoSimpy. See [LICENSE](LICENSE).
