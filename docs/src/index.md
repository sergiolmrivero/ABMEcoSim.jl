# ABMEcoSim.jl

ABMEcoSim.jl is a framework for agent-based simulations, with the
archetype-based Entity Component System [Ark.jl](https://github.com/ark-ecs/Ark.jl)
as the agent engine. It reads the application files of
[EcoSimpy](https://github.com/sergiolmrivero/EcoSimpy), so EcoSimpy models run
in Julia unchanged. It writes the same observer tables, in Parquet by default.
You do not need EcoSimpy to use it.

A model has two halves:

- **The application**: a directory of JSON files that say what exists (agent
  populations, spaces, the schedule) and the values of each scenario. See
  [File format](@ref).
- **The model spec**: Julia code that declares the agent types, the spaces and
  the behaviour. See [Concepts](@ref).

## Install

Once registered: `pkg> add ABMEcoSim`.
Until then: `pkg> add https://github.com/sergiolmrivero/ABMEcoSim.jl`.

ABMEcoSim requires Julia 1.10 or later.

## A 30-second example

The package contains a complete application,
[`examples/simple_economy`](https://github.com/sergiolmrivero/ABMEcoSim.jl/tree/main/examples/simple_economy).
Ten households look for a job in one labour market, in two scenarios. This
runs it in a temporary directory:

```@example quick
using ABMEcoSim

src = joinpath(pkgdir(ABMEcoSim), "examples", "simple_economy")
app = mktempdir()
for d in ("models", "scenarios")
    mkpath(joinpath(app, d))
    for f in readdir(joinpath(src, d))
        cp(joinpath(src, d, f), joinpath(app, d, f))
    end
end
include(joinpath(src, "model.jl"))   # Household, Wages, CGMarket, LabourMarket, build_spec
make_config_json(app)
sim = Simulation(app, build_spec(); seed = 1)
execute_simulation!(sim)
readdir(joinpath(app, "runs"))
```

Each file is a table, read with [`read_observations`](@ref):

```@example quick
files = readdir(joinpath(app, "runs"); join = true)
market = read_observations(only(filter(contains("CG_Market_obs1"), files)))
market.n_employed[1:20]      # scenario low_offer, run 0, steps 0 to 19
```

The [Tutorial](@ref) goes through the files of this example one by one.

## Where next

- [Tutorial](@ref): the example, step by step.
- [File format](@ref): the reference of `model.json` and `scenarios.json`.
- [Concepts](@ref): agents as Ark entities, systems, spaces, schedules, events
  and observers.
- [API](@ref): every exported function and type.
