# EcoSim.jl

[English](README.md) | **Português**

[![EcoSim.jl](https://img.shields.io/badge/EcoSim.jl-0.1.0-9558B2?logo=julia&logoColor=white)](Project.toml)
![Julia](https://img.shields.io/badge/julia-%3E%3D1.10-9558B2?logo=julia&logoColor=white)
![Status](https://img.shields.io/badge/status-alpha-orange)

**Bibliotecas:**
[![Ark.jl](https://img.shields.io/badge/Ark.jl-0.5-4063D8?logo=julia&logoColor=white)](https://github.com/ark-ecs/Ark.jl)
[![Distributions.jl](https://img.shields.io/badge/Distributions.jl-0.25-389826?logo=julia&logoColor=white)](https://github.com/JuliaStats/Distributions.jl)
[![JSON.jl](https://img.shields.io/badge/JSON.jl-1-CB3C33?logo=julia&logoColor=white)](https://github.com/JuliaIO/JSON.jl)
[![Parquet2.jl](https://img.shields.io/badge/Parquet2.jl-0.2-50ABF1?logo=apacheparquet&logoColor=white)](https://gitlab.com/ExpandingMan/Parquet2.jl)
[![Tables.jl](https://img.shields.io/badge/Tables.jl-1-9558B2?logo=julia&logoColor=white)](https://github.com/JuliaData/Tables.jl)

O EcoSim.jl executa modelos do [EcoSimpy](https://github.com/sergiolmrivero/EcoSimpy) em Julia, usando o ECS
baseado em arquétipos [Ark.jl](https://github.com/ark-ecs/Ark.jl) como motor
dos agentes. Ele lê os mesmos `config.json`, `models/model.json` e
`scenarios/*.json` do EcoSimpy e grava as mesmas tabelas dos observadores,
em Parquet por padrão.

## Instalação

```julia
julia> ]
pkg> add https://github.com/sergiolmrivero/EcoSim_jl
```

Quando o EcoSim estiver no registro General, basta `pkg> add EcoSim`. Para
desenvolvimento, `pkg> dev /caminho/para/EcoSim_jl` usa uma cópia local.

Requer Julia 1.10+. Dependências: Ark 0.5, Distributions, JSON, Parquet2, PrecompileTools, Tables.

Um modelo usa o EcoSim como biblioteca: adicione-o ao ambiente do modelo
(`pkg> add EcoSim`, ou `[sources] EcoSim = {url = "https://github.com/sergiolmrivero/EcoSim_jl"}` ou
`{path = "../../EcoSim_jl"}` no seu `Project.toml`) e
`using EcoSim`. Na pré-compilação do pacote é executada uma pequena simulação
([src/precompile.jl](src/precompile.jl)), de modo que o código da biblioteca
é compilado uma vez e guardado em cache; a primeira simulação de um modelo
então começa sem recompilar o EcoSim.

## Um modelo em poucas linhas

Tipos de agente são componentes *tag* mais componentes de estado; o
comportamento fica em sistemas que percorrem consultas; espaços são objetos
Julia comuns.

```julia
using EcoSim

struct Household end                       # tipo de agente (tag)
struct Wages                               # estado; campos = nomes das variáveis no JSON
    reservation_wage::Float64
    wage::Float64
end

mutable struct CGMarket <: AbstractSpace   # space_type "CGMarket" no model.json
    n_agents::Float64
    CGMarket() = new(0.0)
end
EcoSim.update!(m::CGMarket, sim) = (m.n_agents = length(members(sim, "CG_Market")); nothing)

struct UpdateWages <: AbstractSystem end
function EcoSim.update!(::UpdateWages, sim)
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

make_config_json("caminho/da/app")          # como o make_config_json do EcoSimpy
sim = Simulation("caminho/da/app", spec; seed=1)
execute_simulation!(sim)                     # grava runs/*.parquet
```

Principais funções:

| Função | Uso |
|---|---|
| `agent_type!`, `space_type!`, `system!`, `params_type!` | Declarar o modelo |
| `bind!` | Ligar uma variável do JSON a um campo ou a uma função |
| `on_run_start!`, `on_run_end!`, `on_scenario_start!` | Ganchos |
| `param`, `space`, `members`, `agents_of`, `agent_rng` | Acesso durante a *run* |
| `defer!`, `create_agent!`, `kill_agent!` | Mudanças estruturais (aplicadas após as consultas) |
| `schedule_at!`, `schedule_in!`, `every!`, `cancel!` | `EventSchedule` (uma ação e/ou um `Event` do Ark num instante) |
| `on_event!`, `sim_event_type!`, `observe!(sim.world, evento)` | Observers do Ark dos eventos da simulação (`OnRunStart`, `OnStep`, `OnTick`, `OnSpacesTick`, `OnSample`, `OnRunEnd`, `OnSimEvent`, customizados) |
| `run_simulation!(sim; parallel_runs=n)` | *Runs* paralelas em threads (`julia -t n`) |
| `Simulation(...; output=:csv)` | Saída em CSV em vez de Parquet |
| `read_observations(arquivo)` | Lê um arquivo de observações como tabela de colunas |

## Testes

```sh
julia --project=. -t 2 -e 'using Pkg; Pkg.test()'
```

## Exemplo: K+S

[K_S](https://github.com/sergiolmrivero/K_S) é o porte do modelo *Schumpeter meeting
Keynes* do [ecosimpy-K_S](https://github.com/sergiolmrivero/ecosimpy-K_S),
a implementação em EcoSimpy, com os arquivos JSON sem alteração.

## Licença

GPL-3.0, como o EcoSimpy. Veja [LICENSE](LICENSE).
