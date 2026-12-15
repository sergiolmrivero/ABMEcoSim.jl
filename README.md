# ABMEcoSim.jl

[![CI](https://github.com/sergiolmrivero/ABMEcoSim.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/sergiolmrivero/ABMEcoSim.jl/actions/workflows/CI.yml?query=branch%3Amain)
[![Coverage](https://codecov.io/gh/sergiolmrivero/ABMEcoSim.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/sergiolmrivero/ABMEcoSim.jl)
[![Docs: stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://sergiolmrivero.github.io/ABMEcoSim.jl/stable/)
[![Docs: dev](https://img.shields.io/badge/docs-dev-blue.svg)](https://sergiolmrivero.github.io/ABMEcoSim.jl/dev/)
[![Aqua QA](https://raw.githubusercontent.com/JuliaTesting/Aqua.jl/master/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)
![Julia](https://img.shields.io/badge/julia-%3E%3D1.10-9558B2?logo=julia&logoColor=white)
![Status](https://img.shields.io/badge/status-alpha-orange)

**Libraries:**
[![Ark.jl](https://img.shields.io/badge/Ark.jl-0.5-4063D8?logo=julia&logoColor=white)](https://github.com/ark-ecs/Ark.jl)
[![Distributions.jl](https://img.shields.io/badge/Distributions.jl-0.25-389826?logo=julia&logoColor=white)](https://github.com/JuliaStats/Distributions.jl)
[![JSON.jl](https://img.shields.io/badge/JSON.jl-1-CB3C33?logo=julia&logoColor=white)](https://github.com/JuliaIO/JSON.jl)
[![Parquet2.jl](https://img.shields.io/badge/Parquet2.jl-0.2-50ABF1?logo=apacheparquet&logoColor=white)](https://gitlab.com/ExpandingMan/Parquet2.jl)
[![Tables.jl](https://img.shields.io/badge/Tables.jl-1-9558B2?logo=julia&logoColor=white)](https://github.com/JuliaData/Tables.jl)

ABMEcoSim.jl is a framework for agent-based simulations, with the
archetype-based ECS [Ark.jl](https://github.com/ark-ecs/Ark.jl) as the agent
engine. It reads the application files of
[EcoSimpy](https://github.com/sergiolmrivero/EcoSimpy), so EcoSimpy models run
in Julia unchanged. It writes the same observer tables, in Parquet by default.
You do not need EcoSimpy to use it: this README describes everything a model
needs.

A model has two halves:

- **The application**: a directory of JSON files that say what exists (agent
  populations, spaces, the schedule) and the values of each scenario
  (parameters, initial values of the variables, what is observed).
- **The model spec**: Julia code that declares the agent types (as Ark
  components), the spaces and the behaviour (systems).

The JSON files refer to the Julia types by name.

## Install

Once registered: `pkg> add ABMEcoSim`.
Until then: `pkg> add https://github.com/sergiolmrivero/ABMEcoSim.jl`.

To work on the package itself, `pkg> dev /path/to/ABMEcoSim.jl` uses a local
copy. Requires Julia 1.10+. Dependencies: Ark 0.5, Distributions, JSON,
Parquet2, PrecompileTools, Tables.

A small simulation runs while the package precompiles
([src/precompile.jl](src/precompile.jl)). The library code is then cached, so
the first simulation of a model starts without recompiling ABMEcoSim.

## Quickstart: a complete application

[examples/simple_economy](examples/simple_economy) is a minimal complete
application, and the tests run it. Ten households look for a job in one
labour market. A household whose reservation wage is at or below the wage the
market offers is employed. The others lower their reservation wage at every
step. There are two scenarios, with a low and a high offered wage.

### Layout

```
examples/simple_economy/
├── README.md                 walkthrough of the files
├── model.jl                  the model spec (Julia)
├── run.jl                    runs the application in a temp directory
├── models/
│   └── model.json            the schedule, spaces and agent populations
└── scenarios/
    └── scenarios.json        the scenarios: parameters and variables
```

`make_config_json(app)` adds `config.json` (absolute paths), `runs/` (the
output tables) and `results/` to the application directory.

### `models/model.json`

```json
{
  "simulation_name": "simple_economy",
  "model_name": "simple_economy",
  "simulation_parameters": [],
  "schedule": [
    {
      "schedule_type": "SystemSchedule",
      "schedule_name": "main"
    }
  ],
  "spaces": [
    {
      "space_type": "CGMarket",
      "space_name": "CG_Market",
      "has_observer": true
    }
  ],
  "agents": [
    {
      "agent_type": "Household",
      "agent_prefix": "HH",
      "agent_spaces": ["CG_Market"],
      "no_of_agents": 10,
      "has_observer": true
    }
  ]
}
```

### `scenarios/scenarios.json`

```json
{
  "scenarios": [
    {
      "scenario_name": "low_offer",
      "scenario_parameters": [
        {"parameter_name": "no_of_runs", "parameter_value": 2},
        {"parameter_name": "no_of_steps", "parameter_value": 20},
        {"parameter_name": "reset_each_run", "parameter_value": true},
        {"parameter_name": "reset_spaces_each_run", "parameter_value": true}
      ],
      "scenario_variables": [
        {"var_name": "adjustment", "var_type": "sharp", "var_value": 0.05}
      ],
      "spaces_init": {
        "CG_Market": [
          {"var_name": "offered_wage", "var_type": "sharp", "var_value": 8.0, "observed": true},
          {"var_name": "n_members", "var_type": "sharp", "var_value": 0, "observed": true},
          {"var_name": "n_employed", "var_type": "sharp", "var_value": 0, "observed": true},
          {"var_name": "mean_reservation_wage", "var_type": "sharp", "var_value": 0.0, "observed": true}
        ]
      },
      "agents_init": {
        "Household": [
          {"var_name": "reservation_wage", "var_type": "stochastic",
           "var_dist": {"distribution": "uniform", "parameters": {"low": 5, "high": 15}},
           "observed": true},
          {"var_name": "wage", "var_type": "sharp", "var_value": 0.0, "observed": true}
        ]
      }
    },
    {
      "scenario_name": "high_offer",
      "scenario_parameters": [
        {"parameter_name": "no_of_runs", "parameter_value": 2},
        {"parameter_name": "no_of_steps", "parameter_value": 20},
        {"parameter_name": "reset_each_run", "parameter_value": true},
        {"parameter_name": "reset_spaces_each_run", "parameter_value": true}
      ],
      "scenario_variables": [
        {"var_name": "adjustment", "var_type": "sharp", "var_value": 0.05}
      ],
      "spaces_init": {
        "CG_Market": [
          {"var_name": "offered_wage", "var_type": "sharp", "var_value": 11.0, "observed": true},
          {"var_name": "n_members", "var_type": "sharp", "var_value": 0, "observed": true},
          {"var_name": "n_employed", "var_type": "sharp", "var_value": 0, "observed": true},
          {"var_name": "mean_reservation_wage", "var_type": "sharp", "var_value": 0.0, "observed": true}
        ]
      },
      "agents_init": {
        "Household": [
          {"var_name": "reservation_wage", "var_type": "stochastic",
           "var_dist": {"distribution": "uniform", "parameters": {"low": 5, "high": 15}},
           "observed": true},
          {"var_name": "wage", "var_type": "sharp", "var_value": 0.0, "observed": true}
        ]
      }
    }
  ]
}
```

### `model.jl`

```julia
# The Julia half of the simple_economy application. The JSON files refer to
# the names declared here: "agent_type": "Household", "space_type": "CGMarket",
# and the variables of scenarios.json are fields of Wages and CGMarket.

using ABMEcoSim

# Agent type: a tag (an empty struct).
struct Household end

# State of a household. The field names are the variable names of
# "agents_init" -> "Household" in scenarios.json.
struct Wages
    reservation_wage::Float64   # lowest wage the household accepts
    wage::Float64               # wage earned in this step (0.0: unemployed)
end

# Space. Its fields are the variables of "spaces_init" -> "CG_Market".
# A space needs a zero-argument constructor.
mutable struct CGMarket <: AbstractSpace
    offered_wage::Float64
    n_members::Int
    n_employed::Int
    mean_reservation_wage::Float64
    CGMarket() = new(0.0, 0, 0, 0.0)
end

# Behaviour: a system, executed at every step. A household that accepts the
# offered wage is employed; the others lower their reservation wage.
struct LabourMarket <: AbstractSystem end

function ABMEcoSim.update!(::LabourMarket, sim)
    offer = space(sim, "CG_Market", CGMarket).offered_wage
    adjustment = param(sim, "adjustment")              # scenario_variables
    for (es, w) in Query(sim.world, (Wages,); with=(Household,))
        for i in eachindex(es)
            if w.reservation_wage[i] <= offer
                w.wage[i] = offer
            else
                w.wage[i] = 0.0
                w.reservation_wage[i] *= 1 - adjustment * rand(sim.rng)
            end
        end
    end
    return nothing
end

# After the systems, at every step, the market records its members.
function ABMEcoSim.update!(m::CGMarket, sim)
    households = members(sim, "CG_Market")
    wages = [component(sim.world, e, Wages) for e in households]
    m.n_members = length(wages)
    m.n_employed = count(w -> w.wage > 0, wages)
    m.mean_reservation_wage = isempty(wages) ? 0.0 :
        sum(w -> w.reservation_wage, wages) / length(wages)
    return nothing
end

function build_spec()
    spec = ModelSpec()
    agent_type!(spec, Household, Wages(0.0, 0.0))   # tag + prototype components
    space_type!(spec, CGMarket)
    system!(spec, LabourMarket())
    return spec
end
```

### Run it

Paste this into a Julia session where ABMEcoSim is installed. The package
directory is read-only when ABMEcoSim is installed, so the application is
copied to a temporary directory first.

```julia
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
make_config_json(app)                # app/config.json, app/runs/, app/results/
sim = Simulation(app, build_spec(); seed = 1)
execute_simulation!(sim)             # writes app/runs/*.parquet

files = readdir(joinpath(app, "runs"); join = true)
market = read_observations(only(filter(contains("CG_Market_obs1"), files)))
market.n_employed                    # one row per step, run and scenario
```

`read_observations` returns a `NamedTuple` of columns. `examples/simple_economy/run.jl`
does the same steps and prints a summary.

### Adding an agent type

1. In Julia, declare a tag and a component with one field per variable:
   `struct Firm end`, `struct Production; output::Float64; end`. Then call
   `agent_type!(spec, Firm, Production(0.0))`.
2. In `model.json`, add a population to `agents`:
   `{"agent_type": "Firm", "agent_prefix": "F", "no_of_agents": 3, "has_observer": true}`.
3. In `scenarios.json`, add an entry to `agents_init` of every scenario:
   `"Firm": [{"var_name": "output", "var_type": "sharp", "var_value": 1.0, "observed": true}]`.
   **Agents are created only for the agent types that have an `agents_init`
   entry in the first scenario.**
4. Write the behaviour as a system over `Query(sim.world, (Production,); with=(Firm,))`.

## The application files in brief

The full reference is
[File format](https://sergiolmrivero.github.io/ABMEcoSim.jl/dev/file_format/)
in the documentation (source:
[docs/src/file_format.md](docs/src/file_format.md)).

**Directory.** `Simulation(app, spec)` reads `app/config.json`. From it, it
uses only `paths.models`, `paths.scenarios` and `paths.runs`. It then reads
`<models>/model.json` and `<scenarios>/scenarios.json`; other names can be
given with the `model_file` and `scenarios_file` keywords. When a
`Simulation` is created, the old `.parquet` and `.csv` files in `runs/` are
deleted (`clean_run = false` keeps them).

**Two layouts.** Every list of definitions with a `*_name` key (or
`agent_prefix`) can also be written as a dict keyed by that name. For example,
`"agents": {"HH": {"agent_type": "Household", "no_of_agents": 10}}` and
`"scenario_parameters": {"no_of_runs": 2}`. In the dict form,
`scenario_variables` needs a group level:
`{"Scenario": {"adjustment": {"var_value": 0.05}}}`. The list form above is
the one EcoSimpy writes.

**`model.json`**

| Key | Default | Meaning |
|---|---|---|
| `simulation_name` | `"simulation"` | Prefix of the output files and the `simulation` column |
| `model_name` | `simulation_name` | Stored as `sim.model_name` |
| `simulation_parameters` | none | `seed` (overridden by the `seed` keyword) and `parallel_runs` |
| `schedule` | `SystemSchedule` | List of `{"schedule_name", "schedule_type", ...}`; only the **last** entry is used |
| `spaces` | none | List of `{"space_name", "space_type", "has_observer"}` |
| `agents` | none | List of populations (below) |
| `agents_classes`, `space_variables` | | Accepted and ignored |

`schedule_type` is `"SystemSchedule"` (alias `"MixedSchedule"`) or
`"EventSchedule"`. Other keys of the entry are passed as keyword arguments,
for example `"ticks"`, `"sampling"` and `"tie_break"` of `EventSchedule`.
`space_type` (default: `space_name`) is the name given to `space_type!`.

A population of `agents` has these keys:

| Key | Default | Meaning |
|---|---|---|
| `agent_prefix` | required | Agents are named `<prefix>_0`, `<prefix>_1`, … |
| `agent_type` | `agent_prefix` | The name given to `agent_type!` (by default, the tag's type name) |
| `agent_role` | `"default"` | Several populations of one type can have different roles |
| `agent_spaces` | `[]` | Names of the spaces the agents are members of |
| `no_of_agents` | `0` | |
| `has_observer` | `false` | Writes a table of the observed variables of the type and role |

An undeclared `agent_type` or `space_type` raises an error such as
`ArgumentError: agent type Firm of F is not declared (agent_type!)`.

**`scenarios.json`**: `{"scenarios": [ ... ]}`. Each scenario has:

| Key | Meaning |
|---|---|
| `scenario_name` | Required in the list form; the `scenario` column |
| `scenario_parameters` | `no_of_runs` (1), `no_of_steps` (10), `step_unit` (`"step"` or `"time"`), `step_interval` (1), `reset_each_run` (false), `reset_spaces_each_run` (false), and any other value, read with `param(sim, name)` |
| `scenario_variables` | Variables of the scenario, read with `param(sim, name)` |
| `spaces_init` | `{space name or space_type: [variables]}`; the space name wins. Only the space variables listed here can be observed |
| `agents_init` | `{agent_type: [variables]}` |

A run has the steps `0, step_interval, …` below `no_of_steps`. With
`reset_each_run`, the agent variables are drawn again at each run, and with
`reset_spaces_each_run` also the space variables. Otherwise they are drawn
once per scenario, and the state carries over from one run to the next.

**Variables**

| Key | Meaning |
|---|---|
| `var_name` | Name of the field it sets (required in the list form) |
| `var_type` | `"stochastic"`: drawn from `var_dist`. Anything else (`"sharp"`, `"deterministic"`, …): the fixed `var_value` |
| `var_value` | The value (`var_init_value` is also accepted) |
| `var_dist` | `{"distribution": name, "parameters": {...} or [...]}`, or a numpy expression such as `"np.random.uniform(5.0, 15.0)"` (parsed, never evaluated) |
| `observed` | `true`: the variable is a column of the observer table. The observed variables are those of the first scenario |

The distributions and their parameters (defaults in parentheses) are:
`normal` (`loc` 0, `scale` 1), `uniform` (`low` 0, `high` 1), `lognormal`
(`mean` 0, `sigma` 1), `exponential` (`scale` 1), `beta` (`a`, `b`), `gamma`
(`shape`, `scale` 1), `triangular` (`left`, `mode`, `right`), `bernoulli`
(`p` 0.5), `binomial` (`n`, `p`), `poisson` (`lam` 1), `randint` (`low`,
`high`), `choice` (`a`, `p`) and `multinomial` (`n`, `pvals`). A list of
parameters is read in this order.

**Variables and fields.** An agent variable sets the field with the same name
in one of the components of its agent type. `bind!(spec, Tag, "name", C, :field)`
maps it to another field, and `bind!(spec, Tag, "name", C, getter)` to a
computed, observed-only value. A space variable sets the field of the space
with the same name, converted to the field type. A variable without a field
is ignored, with a message.

**Output.** There is one file per observer for the whole simulation:
`runs/<simulation_name>_<observer>_<YYYY-MM-DDTHH_MM>.parquet`. The observer is
`<agent_type>_obs1`, `<agent_type>_<role>_obs1` or `<space_name>_obs1`. The
columns are `simulation`, `observer`, `scenario`, `run` (from 0), `step`,
`sim_time` (with `EventSchedule` only), `time` (wall clock), then
`agent_name` and `agent_role` (or `space_name`), then the observed variables.
There is one row per agent (or space) and step, recorded after the systems and
the spaces. `Simulation(app, spec; output = :csv)` writes CSV instead.

## API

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

See the [documentation](https://sergiolmrivero.github.io/ABMEcoSim.jl/dev/) for
a tutorial, the concepts and the API reference.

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
