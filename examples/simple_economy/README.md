# simple_economy: a minimal complete ABMEcoSim application

Ten households look for a job in one labour market (`CG_Market`). The market
offers a fixed wage. At every step, a household whose reservation wage is at or
below the offer is employed at that wage. The others stay unemployed and lower
their reservation wage by a random fraction, up to `adjustment` (5%). The
market records how many members it has, how many are employed, and their mean
reservation wage.

There are two scenarios: `low_offer` (offered wage 8.0) and `high_offer`
(11.0), with 2 runs of 20 steps each. Initial reservation wages are drawn
uniformly in [5, 15), again at the start of every run.

## Run it

From a clone of the repository:

```sh
julia --project=. examples/simple_economy/run.jl
```

With ABMEcoSim installed in the active environment:

```julia
include(joinpath(pkgdir(ABMEcoSim), "examples", "simple_economy", "run.jl"))
```

`run.jl` copies `models/` and `scenarios/` to a temporary directory and calls
`make_config_json` there. It then runs the simulation, lists the files written
to `runs/`, and prints part of the two observer tables:

```
CG_Market, last step of each run:
scenario    run  employed  mean reservation wage
low_offer   0    6         8.09
low_offer   1    9         7.67
high_offer  0    10        9.16
high_offer  1    10        8.04
```

To run the application in place instead, call `make_config_json` on this
directory. This writes `config.json`, `runs/` and `results/` here. Git ignores
them: `config.json` holds absolute paths, so it cannot be shared.

## Files

```
simple_economy/
├── README.md                 this file
├── model.jl                  Julia: agent type, components, space, system, build_spec()
├── run.jl                    copies the app to a temp dir, runs it, prints a summary
├── models/model.json         what exists: schedule, spaces, agent populations
└── scenarios/scenarios.json  the values: parameters and variables of each scenario
```

### `models/model.json`

| Key | Value here | Meaning |
|---|---|---|
| `simulation_name` | `"simple_economy"` | Prefix of the output file names |
| `simulation_parameters` | `[]` | Optional `seed` and `parallel_runs`. `seed = 1` is passed to `Simulation` instead |
| `schedule` | one `SystemSchedule` | At each step: the systems, then the spaces, then the observers |
| `spaces[0]` | `CG_Market` of type `CGMarket` | `space_type` is the Julia type registered with `space_type!` |
| `spaces[0].has_observer` | `true` | Writes `simple_economy_CG_Market_obs1_<time>.parquet` |
| `agents[0].agent_type` | `"Household"` | The tag registered with `agent_type!` |
| `agents[0].agent_prefix` | `"HH"` | Agents are named `HH_0` … `HH_9` |
| `agents[0].agent_spaces` | `["CG_Market"]` | The agents are `members(sim, "CG_Market")` |
| `agents[0].no_of_agents` | `10` | |
| `agents[0].has_observer` | `true` | Writes `simple_economy_Household_obs1_<time>.parquet` |

### `scenarios/scenarios.json`

Each scenario has these parts:

- `scenario_parameters`: `no_of_runs`, `no_of_steps`, and `reset_each_run`
  (draw the agent variables again at each run). `reset_spaces_each_run` does the
  same for the space variables.
- `scenario_variables`: `adjustment`, read in Julia with
  `param(sim, "adjustment")`.
- `spaces_init` → `CG_Market`: one entry per field of `CGMarket`. All four have
  `"observed": true`, so they are the columns of the market table. A space
  variable is observed only if it is listed here.
- `agents_init` → `Household`: one entry per field of `Wages`.
  `reservation_wage` is `stochastic`, drawn from
  `{"distribution": "uniform", "parameters": {"low": 5, "high": 15}}`. `wage`
  is `sharp`: a fixed `var_value`.

> **Important:** agents are created only for the agent types that have an
> `agents_init` entry in the **first** scenario. Remove `"Household"` from
> `agents_init` and the simulation has no agents.

### `model.jl`

- `struct Household end`: the tag of the agent type. Its name is the
  `agent_type` of `model.json`, and the key of `agents_init`.
- `struct Wages`: the state of a household. A JSON variable is matched to the
  component field with the same name. `bind!` maps other names.
- `mutable struct CGMarket <: AbstractSpace`: the space. `spaces_init` sets
  its fields by name, and the observer reads them by name.
- `LabourMarket <: AbstractSystem` with `update!`: the behaviour, a loop over
  an Ark `Query` of the households' `Wages`.
- `update!(::CGMarket, sim)`: the market's own step, after the systems.
- `build_spec()`: declares all of the above in a `ModelSpec`.

The full reference of the files is in
[docs/src/file_format.md](../../docs/src/file_format.md).
