using Aqua
using ABMEcoSim
using JSON
using Random
using Test

#################################
### Test models
#################################

# simple_economy (examples of EcoSimpy, old file format): households lower
# their reservation wage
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

function simple_spec()
    spec = ModelSpec()
    agent_type!(spec, Household, Wages(0.0, 0.0))
    space_type!(spec, CGMarket)
    system!(spec, UpdateWages())
    return spec
end

"A copy of the simple_economy application in a new temporary directory"
function simple_app()
    dir = mktempdir()
    src = joinpath(@__DIR__, "apps", "simple_economy")
    for sub in ("models", "scenarios")
        mkpath(joinpath(dir, sub))
        for f in readdir(joinpath(src, sub))
            cp(joinpath(src, sub, f), joinpath(dir, sub, f))
        end
    end
    make_config_json(dir)
    return dir
end

"An application written from dicts"
function write_app(model, scenarios)
    dir = mktempdir()
    mkpath(joinpath(dir, "models")); mkpath(joinpath(dir, "scenarios"))
    open(io -> JSON.json(io, model), joinpath(dir, "models", "model.json"), "w")
    open(io -> JSON.json(io, scenarios), joinpath(dir, "scenarios", "scenarios.json"), "w")
    make_config_json(dir)
    return dir
end

# a custom Ark event of the simulation
const OnPing = sim_event_type!(:OnPing)

runs_files(dir) = sort(filter(f -> endswith(f, ".parquet"), readdir(joinpath(dir, "runs"); join=true)))

#################################
### Tests
#################################

@testset "ABMEcoSim.jl" begin

@testset "package quality (Aqua)" begin
    Aqua.test_all(ABMEcoSim)
end

@testset "file formats" begin
    old = Dict("simulation_name" => "s", "agents_classes" => ["A"],
               "schedule" => [Dict("schedule_type" => "MixedSchedule", "schedule_name" => "S")],
               "spaces" => [Dict("space_name" => "M", "space_type" => "Market")],
               "agents" => [Dict("agent_type" => "A", "agent_prefix" => "a", "agent_spaces" => ["M"],
                                 "no_of_agents" => 2)])
    new = normalize_model_defs(old)
    @test !haskey(new, "agents_classes")
    @test new["agents"]["a"]["agent_role"] == DEFAULT_ROLE
    @test new["agents"]["a"]["agent_spaces"] == ["M"]
    @test new["schedule"]["S"]["schedule_type"] == "MixedSchedule"
    @test normalize_model_defs(new) == new                  # idempotent
    single = normalize_model_defs(Dict("schedule" => Dict("schedule_type" => "EventSchedule")))
    @test only(values(single["schedule"]))["schedule_type"] == "EventSchedule"

    scn = normalize_scenarios_defs(Dict("scenarios" => [Dict(
        "scenario_name" => "S1",
        "scenario_parameters" => [Dict("parameter_name" => "no_of_runs", "parameter_value" => 2)],
        "scenario_variables" => [Dict("var_name" => "gdp", "var_value" => 1.0)],
        "agents_init" => Dict("A" => [Dict("var_name" => "x", "var_value" => 1)]))]))
    s1 = scn["scenarios"]["S1"]
    @test s1["scenario_parameters"]["no_of_runs"] == 2
    @test s1["scenario_variables"]["Scenario"]["gdp"]["var_value"] == 1.0
    @test s1["agents_init"]["A"]["x"]["var_name"] == "x"
    @test normalize_scenarios_defs(scn) == scn
end

@testset "variables and distributions" begin
    rng = Xoshiro(1)
    d = parse_dist_expression("np.random.uniform(5.0, 15.0)")
    @test d["distribution"] == "uniform" && d["parameters"]["low"] == 5.0 && d["parameters"]["high"] == 15.0
    @test parse_dist_expression("np.random.normal(loc=1, scale=2)")["parameters"]["scale"] == 2
    @test parse_dist_expression("np.random.choice([1, 2, 3])")["parameters"]["a"] == [1, 2, 3]
    @test_throws ArgumentError parse_dist_expression("__import__('os')")
    @test all(5 <= draw(rng, "uniform", [5, 15]) < 15 for _ in 1:100)
    @test all(draw(rng, "randint", [2, 4]) in (2, 3) for _ in 1:100)
    @test draw(rng, "bernoulli", Dict("p" => 1.0)) === true
    @test draw(rng, "np.random.choice", Dict("a" => ["x"])) == "x"
    @test sum(draw(rng, "multinomial", Dict("n" => 10, "pvals" => [0.5, 0.5]))) == 10
    @test_throws ArgumentError draw(rng, "nonexistent", nothing)
    @test_throws ArgumentError draw(rng, "beta", Dict("a" => 1.0))      # b is required
    v = EntityVar(Dict("var_name" => "k", "var_type" => "stochastic",
                       "var_dist" => Dict("distribution" => "lognormal",
                                          "parameters" => Dict("mean" => 0.0, "sigma" => 0.1))))
    @test generate_value(rng, v) > 0
    @test generate_value(rng, EntityVar(Dict("var_name" => "c", "var_value" => 3))) == 3
end

@testset "utilities" begin
    w = Wages(10.0, 1.0)
    @test setfields(w; wage=2) == Wages(10.0, 2.0)
    @test setfield(w, :reservation_wage, 3) == Wages(3.0, 1.0)
    @test_throws ArgumentError setfields(w; nope=1)
    @test derived_seed(42, "S", 0) == derived_seed(42, "S", 0)
    @test derived_seed(42, "S", 0) != derived_seed(42, "S", 1)
    @test derived_seed(42, "ab", "c") != derived_seed(42, "a", "bc")
    s = sample_without_replacement(Xoshiro(1), 1:10, 4)
    @test length(unique(s)) == 4
    @test weighted_index(Xoshiro(1), [0.0, 1.0, 0.0]) == 2
end

@testset "simple_economy (old format, SystemSchedule)" begin
    dir = simple_app()
    sim = Simulation(dir, simple_spec(); seed=1)
    execute_simulation!(sim)
    @test no_of_agents(sim) == 5
    @test sim.schedule isa SystemSchedule
    @test length(members(sim, "CG_Market")) == 5
    @test param(sim, "gdp") == 123456789.0
    files = runs_files(dir)
    @test length(files) == 1 && occursin("simple_economy_Household_obs1_", files[1])
    t = read_observations(files[1])
    @test length(t.run) == 5 * 60 * 3
    @test Set(t.run) == Set([0, 1, 2]) && maximum(t.step) == 59
    @test all(1.0 .<= t.reservation_wage .< 15.0)
    @test t.agent_name[1:5] == ["HH_0", "HH_1", "HH_2", "HH_3", "HH_4"]

    # the same seed gives the same observations; parallel runs give the same file
    dir2 = simple_app()
    execute_simulation!(Simulation(dir2, simple_spec(); seed=1); parallel_runs=3)
    t2 = read_observations(only(runs_files(dir2)))
    @test t2.reservation_wage == t.reservation_wage
    @test t2.run == t.run && t2.agent_name == t.agent_name

    # another seed, other values; CSV output
    dir3 = simple_app()
    execute_simulation!(Simulation(dir3, simple_spec(); seed=2, output=:csv))
    csv = only(filter(f -> endswith(f, ".csv"), readdir(joinpath(dir3, "runs"); join=true)))
    lines = readlines(csv)
    @test length(lines) == 901
    @test startswith(lines[1], "simulation,observer,scenario,run,step,time,agent_name,agent_role,reservation_wage,wage")
end

# an event-oriented model: a source that schedules arrivals; one agent per arrival
struct Source end
struct Customer end
struct Count
    n::Int
end
mutable struct Queue <: AbstractSpace
    arrivals::Float64
    log::Vector{Tuple{Float64,Int,Symbol}}
    Queue() = new(0.0, Tuple{Float64,Int,Symbol}[])
end

@testset "EventSchedule, agents created and removed" begin
    model = Dict("simulation_name" => "ev", "model_name" => "ev",
                 "schedule" => Dict("Sched" => Dict("schedule_type" => "EventSchedule", "ticks" => false,
                                                    "tie_break" => "fifo")),
                 "spaces" => Dict("Q" => Dict("space_type" => "Queue", "has_observer" => true)),
                 "agents" => Dict("SRC" => Dict("agent_type" => "Source", "no_of_agents" => 1,
                                                "agent_spaces" => ["Q"], "has_observer" => true),
                                  "C" => Dict("agent_type" => "Customer", "no_of_agents" => 0,
                                              "agent_spaces" => ["Q"])))
    scenarios = Dict("scenarios" => Dict("S" => Dict(
        "scenario_parameters" => Dict("no_of_runs" => 2, "no_of_steps" => 5, "reset_each_run" => true),
        "spaces_init" => Dict("Q" => Dict("arrivals" => Dict("var_value" => 0.0, "observed" => true))),
        "agents_init" => Dict("Source" => Dict("n" => Dict("var_value" => 0, "observed" => true)),
                              "Customer" => Dict("n" => Dict("var_value" => 7))))))
    dir = write_app(model, scenarios)
    spec = ModelSpec(agent_rng=true)
    agent_type!(spec, Source, Count(0))
    agent_type!(spec, Customer, Count(0))
    space_type!(spec, Queue)
    ABMEcoSim.start_run!(q::Queue, sim) = (q.arrivals = 0.0; empty!(q.log); nothing)
    on_run_start!(spec) do sim
        q = space(sim, "Q", Queue)
        src = only(agents_of(sim, Source))
        # priorities: lower first at the same time; fifo among equal priorities
        schedule_at!(sim, 0.5, s -> push!(q.log, (sim_time(s), 2, :b)); priority=2)
        schedule_at!(sim, 0.5, s -> push!(q.log, (sim_time(s), 1, :a)); priority=1)
        ev = schedule_at!(sim, 0.7, s -> push!(q.log, (sim_time(s), 0, :cancelled)))
        cancel!(ev)
        every!(sim; priority=10, agent=src) do s
            q.arrivals += 1
            modify!(c -> Count(c.n + 1), s.world, src, Count)
            c = create_agent!(s, "C")
            # the customer's event is skipped: it leaves before
            schedule_in!(s, 0.5, x -> push!(q.log, (sim_time(x), 0, :customer)); agent=c)
            kill_agent!(s, c)
        end
    end
    sim = Simulation(dir, spec; seed=3)
    execute_simulation!(sim)
    q = space(sim, "Q", Queue)
    @test q.log == [(0.5, 1, :a), (0.5, 2, :b)]
    @test q.arrivals == 5
    @test length(agents_of(sim, Customer)) == 0        # all removed
    @test members(sim, "Q") == agents_of(sim, Source)
    files = runs_files(dir)
    src_obs = read_observations(only(filter(f -> occursin("Source_obs1", f), files)))
    @test src_obs.n == [1, 2, 3, 4, 5, 1, 2, 3, 4, 5]   # reset_each_run draws n = 0 again
    @test src_obs.sim_time == Float64[0, 1, 2, 3, 4, 0, 1, 2, 3, 4]
    q_obs = read_observations(only(filter(f -> occursin("Q_obs1", f), files)))
    @test q_obs.arrivals == Float64[1, 2, 3, 4, 5, 1, 2, 3, 4, 5]
    @test_throws ArgumentError schedule_at!(Simulation(dir, ModelSpec()), 1.0, identity)

    # the observers are Ark observers of OnSample
    @test all(o -> o isa SimObserver && o.ark isa Observer, sim.observers)
    @test length(sim.ark_observers) == 2 + length(sim.observers)     # OnTick, OnSpacesTick
end

@testset "Ark events and observers" begin
    @test OnSample isa Event && event_name(OnPing) == :OnPing
    @test_throws ArgumentError sim_event_type!(:OnPing)
    model = Dict("simulation_name" => "ark", "model_name" => "ark",
                 "schedule" => Dict("Sched" => Dict("schedule_type" => "EventSchedule", "ticks" => true)),
                 "spaces" => Dict("Q" => Dict("space_type" => "Queue", "has_observer" => false)),
                 "agents" => Dict("SRC" => Dict("agent_type" => "Source", "no_of_agents" => 2,
                                                "agent_spaces" => ["Q"], "has_observer" => true)))
    scenarios = Dict("scenarios" => Dict("S" => Dict(
        "scenario_parameters" => Dict("no_of_runs" => 2, "no_of_steps" => 3, "reset_each_run" => true),
        "spaces_init" => Dict("Q" => Dict("arrivals" => Dict("var_value" => 0.0))),
        "agents_init" => Dict("Source" => Dict("n" => Dict("var_value" => 0, "observed" => true))))))
    dir = write_app(model, scenarios)
    spec = ModelSpec()
    agent_type!(spec, Source, Count(0))
    agent_type!(spec, Customer, Count(0))
    space_type!(spec, Queue)
    log = Symbol[]
    on_event!((sim, e) -> push!(log, :run_start), spec, OnRunStart)
    on_event!((sim, e) -> push!(log, :run_end), spec, OnRunEnd)
    on_event!((sim, e) -> push!(log, :tick), spec, OnTick)
    on_event!((sim, e) -> push!(log, :sample), spec, OnSample)
    # OnSimEvent filtered by the components of the agent; a custom event
    on_event!(spec, OnSimEvent; with=(Source,)) do sim, e
        modify!(c -> Count(c.n + 1), sim.world, e, Count)
    end
    on_event!((sim, e) -> push!(log, :ping), spec, OnPing)
    on_run_start!(spec) do sim
        for src in agents_of(sim, Source)
            schedule_at!(sim, 0.5, s -> nothing; agent=src)
        end
        schedule_at!(sim, 1.5, s -> nothing)              # zero entity: not filtered in
        ev = schedule_at!(sim, 2.5, OnPing)
        @test ev.event == OnPing && ev.tag == :OnPing
    end
    sim = Simulation(dir, spec; seed=1)
    execute_simulation!(sim)
    run = [:run_start, :tick, :sample, :tick, :sample, :tick, :sample, :ping, :run_end]
    @test log == vcat(run, run)
    t = read_observations(only(runs_files(dir)))
    @test t.n == [0, 0, 1, 1, 1, 1, 0, 0, 1, 1, 1, 1]
    @test length(sim.ark_observers) == 2 + 1 + 6
end

# agent by agent (EcoSimpy's step()) with AgentSteps and roles
struct Walker end
struct Pos
    x::Float64
end
ABMEcoSim.agent_step!(::Walker, sim, e) = modify!(p -> Pos(p.x + 1), sim.world, e, Pos)

@testset "AgentSteps, roles and bindings" begin
    model = Dict("simulation_name" => "walk",
                 "schedule" => Dict("S" => Dict("schedule_type" => "MixedSchedule")),
                 "agents" => Dict("W" => Dict("agent_type" => "Walker", "no_of_agents" => 3, "has_observer" => true),
                                  "R" => Dict("agent_type" => "Walker", "agent_role" => "runner",
                                              "no_of_agents" => 2, "has_observer" => true)))
    scenarios = Dict("scenarios" => Dict("S" => Dict(
        "scenario_parameters" => Dict("no_of_steps" => 4),
        "agents_init" => Dict("Walker" => Dict(
            "x" => Dict("var_type" => "stochastic", "observed" => true,
                        "var_dist" => Dict("distribution" => "uniform", "parameters" => [0, 1])),
            "double_x" => Dict("var_value" => 0.0, "observed" => true))))))
    dir = write_app(model, scenarios)
    spec = ModelSpec()
    agent_type!(spec, Walker, Pos(0.0))
    bind!(spec, Walker, "double_x", Pos, p -> 2p.x)
    system!(spec, AgentSteps())
    sim = Simulation(dir, spec; seed=5)
    execute_simulation!(sim)
    @test length(agents_of(sim, Walker)) == 5
    @test length(agents_of(sim, Walker, "runner")) == 2
    @test all(agent_role(sim, e) == "runner" for e in agents_of(sim, Walker, "runner"))
    @test all(4 <= component(sim.world, e, Pos).x < 5 for e in agents_of(sim, Walker))
    files = runs_files(dir)
    @test any(f -> occursin("Walker_obs1", f), files) && any(f -> occursin("Walker_runner_obs1", f), files)
    t = read_observations(only(filter(f -> occursin("Walker_runner_obs1", f), files)))
    @test t.double_x == 2 .* t.x
    @test all(t.agent_role .== "runner")
end

# the example of the README: run.jl is executed in a module of its own (its
# types have the same names as those of the test models above)
@testset "examples/simple_economy" begin
    example = joinpath(pkgdir(ABMEcoSim), "examples", "simple_economy")
    m = redirect_stdout(devnull) do
        @eval module SimpleEconomyExample
            include($(joinpath(example, "run.jl")))
        end
    end
    @test no_of_agents(m.sim) == 10
    @test [s.name for s in m.sim.scenarios] == ["low_offer", "high_offer"]
    files = readdir(joinpath(m.app, "runs"))
    @test length(files) == 2
    @test any(f -> startswith(f, "simple_economy_Household_obs1_") && endswith(f, ".parquet"), files)
    @test any(f -> startswith(f, "simple_economy_CG_Market_obs1_") && endswith(f, ".parquet"), files)

    hh = m.households
    @test collect(keys(hh)) == [:simulation, :observer, :scenario, :run, :step, :time,
                                :agent_name, :agent_role, :reservation_wage, :wage]
    @test length(hh.run) == 10 * 20 * 2 * 2          # agents × steps × runs × scenarios
    @test all(0 .< hh.reservation_wage .< 15)
    @test all(w -> w in (0.0, 8.0, 11.0), hh.wage)

    mk = m.market
    @test collect(keys(mk)) == [:simulation, :observer, :scenario, :run, :step, :time, :space_name,
                                :offered_wage, :n_members, :n_employed, :mean_reservation_wage]
    @test length(mk.run) == 20 * 2 * 2
    @test all(mk.n_members .== 10)
    @test Set(mk.offered_wage) == Set([8.0, 11.0])
    # the model does something: employment grows during a run
    first_step = mk.n_employed[mk.step .== 0]
    last_step = mk.n_employed[mk.step .== 19]
    @test all(last_step .>= first_step) && sum(last_step) > sum(first_step)

    # the README shows the files of the example verbatim
    text(path) = replace(read(path, String), "\r\n" => "\n")    # Windows checkouts
    readme = text(joinpath(pkgdir(ABMEcoSim), "README.md"))
    for f in ("models/model.json", "scenarios/scenarios.json", "model.jl")
        @test occursin(strip(text(joinpath(example, f))), readme)
    end
end

@testset "docstrings of the exported names" begin
    ark = names(ABMEcoSim.Ark)                  # re-exported; documented by Ark.jl
    own = filter(n -> n != :ABMEcoSim && !(n in ark), names(ABMEcoSim))
    @test isempty(filter(n -> !Base.Docs.hasdoc(ABMEcoSim, n), own))
end

end
