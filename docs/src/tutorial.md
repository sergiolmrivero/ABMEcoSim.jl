# Tutorial

This tutorial goes through
[`examples/simple_economy`](https://github.com/sergiolmrivero/ABMEcoSim.jl/tree/main/examples/simple_economy),
a minimal complete application. Every block on this page is executed when the
documentation is built, on the files of the example as they are in the
package.

The model: ten households look for a job in one labour market, `CG_Market`.
The market offers a fixed wage. At every step, a household whose reservation
wage is at or below the offer is employed at that wage. The others stay
unemployed and lower their reservation wage by a random fraction. The market
records how many of its members are employed.

## 1. The application directory

An application is a directory with `models/model.json` and
`scenarios/scenarios.json`. The package directory is read-only when
ABMEcoSim is installed, so we copy the application to a temporary directory:

```@example tutorial
using ABMEcoSim

src = joinpath(pkgdir(ABMEcoSim), "examples", "simple_economy")
app = mktempdir()
for d in ("models", "scenarios")
    mkpath(joinpath(app, d))
    for f in readdir(joinpath(src, d))
        cp(joinpath(src, d, f), joinpath(app, d, f))
    end
end
readdir(app)
```

[`make_config_json`](@ref) writes `config.json` with the absolute paths of the
application, and creates `runs/` (where the observer tables go) and
`results/`:

```@example tutorial
make_config_json(app)
print(read(joinpath(app, "config.json"), String))
```

Only `paths.models`, `paths.scenarios` and `paths.runs` are used. Because the
paths are absolute, `config.json` is generated on each machine, not shared.

## 2. `models/model.json`: what exists

```@example tutorial
using Markdown # hide
showfile(path, lang) = Markdown.parse("```$lang\n" * strip(read(path, String)) * "\n```") # hide
showfile(joinpath(app, "models", "model.json"), "json") # hide
```

- `simulation_name` is the prefix of the output files.
- `schedule`: a [`SystemSchedule`](@ref). At each step it runs the systems,
  then the spaces, then the observers.
- `spaces`: one space named `CG_Market`. Its `space_type`, `"CGMarket"`, is the
  name of a Julia type declared with [`space_type!`](@ref). `has_observer`
  makes the simulation write a table of its observed variables.
- `agents`: one population of 10 agents, named `HH_0` to `HH_9`. Their
  `agent_type`, `"Household"`, is a Julia tag declared with
  [`agent_type!`](@ref). They are members of `CG_Market`.

## 3. `scenarios/scenarios.json`: the values

```@example tutorial
showfile(joinpath(app, "scenarios", "scenarios.json"), "json") # hide
```

Each scenario has four parts:

- `scenario_parameters`: 2 runs of 20 steps each. `reset_each_run` draws the
  agent variables again at the start of each run, and
  `reset_spaces_each_run` does the same for the space variables.
- `scenario_variables`: `adjustment`, read in Julia with
  `param(sim, "adjustment")`.
- `spaces_init`: the initial values of the fields of `CG_Market`. The two
  scenarios differ only in `offered_wage`. Every variable has
  `"observed": true`, so all of them are columns of the market's table.
- `agents_init`: the initial values of the households' fields.
  `reservation_wage` is `stochastic`: each household draws it from a uniform
  distribution on [5, 15). `wage` is `sharp`: a fixed value.

!!! warning "agents_init creates the agents"
    Agents are created only for the agent types that have an `agents_init`
    entry in the **first** scenario. This is how EcoSimpy behaves too.

## 4. The model in Julia

```@example tutorial
showfile(joinpath(src, "model.jl"), "julia") # hide
```

```@example tutorial
include(joinpath(src, "model.jl"))
nothing # hide
```

- `Household` is an empty struct: an Ark *tag* component that marks the
  agents of the type.
- `Wages` is a component. Its field names match the variables of
  `agents_init`, which is how the JSON values find their fields.
- `CGMarket` is a space: a mutable struct with a zero-argument constructor.
  Its fields match `spaces_init`.
- `LabourMarket` is a system. Its `update!` method runs at every step and loops
  over an Ark `Query` of the `Wages` of the households.
- `update!(::CGMarket, sim)` is the market's own step, after the systems.
- `build_spec()` puts them together in a [`ModelSpec`](@ref).

## 5. Create and run the simulation

```@example tutorial
sim = Simulation(app, build_spec(); seed = 1)
initialize_simulation!(sim)
```

After [`initialize_simulation!`](@ref), the agents exist:

```@example tutorial
hh = members(sim, "CG_Market")
[agent_name(sim, e) => component(sim.world, e, Wages) for e in hh[1:3]]
```

[`run_simulation!`](@ref) runs every scenario, then closes the output files
([`execute_simulation!`](@ref) does both steps at once):

```@example tutorial
run_simulation!(sim)
readdir(joinpath(app, "runs"))
```

## 6. Read the output

There is one table per observer, with one row per agent (or space) and step:

```@example tutorial
files = readdir(joinpath(app, "runs"); join = true)
households = read_observations(only(filter(contains("Household_obs1"), files)))
keys(households)
```

```@example tutorial
market = read_observations(only(filter(contains("CG_Market_obs1"), files)))
final = findall(==(19), market.step)
[(market.scenario[i], market.run[i], Int(market.n_employed[i])) for i in final]
```

With the higher offer, every household is employed by the end of each run.
The columns are described in [Output](@ref output).

## 7. Next steps

- Add an agent type. Declare a tag and a component in Julia, add a population
  to `agents` in `model.json`, and add an `agents_init` entry to every
  scenario.
- Read the [File format](@ref) reference for every key, the distributions,
  and how variables map to fields ([`bind!`](@ref)).
- Read [Concepts](@ref) for event-driven schedules, Ark observers and
  structural changes during a run.
