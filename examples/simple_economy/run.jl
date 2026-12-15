# Runs the simple_economy example in a temporary copy of the application
# (the package directory is read-only when ABMEcoSim is installed).
#
#     julia --project=<an environment with ABMEcoSim> run.jl

using ABMEcoSim

src = joinpath(pkgdir(ABMEcoSim), "examples", "simple_economy")
app = mktempdir()
for d in ("models", "scenarios")
    mkpath(joinpath(app, d))
    for f in readdir(joinpath(src, d))
        cp(joinpath(src, d, f), joinpath(app, d, f))
    end
end
include(joinpath(src, "model.jl"))
make_config_json(app)                       # writes app/config.json, runs/, results/
sim = Simulation(app, build_spec(); seed = 1)
execute_simulation!(sim)                    # writes the observer tables to app/runs/

files = filter(endswith(".parquet"), readdir(joinpath(app, "runs"); join = true))
println("\nFiles in runs/:")
foreach(f -> println("  ", basename(f)), files)

market = read_observations(only(filter(contains("CG_Market_obs1"), files)))
println("\nCG_Market, last step of each run:")
println(rpad("scenario", 12), rpad("run", 5), rpad("employed", 10), "mean reservation wage")
for i in eachindex(market.step)
    market.step[i] == maximum(market.step) || continue
    println(rpad(market.scenario[i], 12), rpad(market.run[i], 5),
            rpad(Int(market.n_employed[i]), 10), round(market.mean_reservation_wage[i]; digits = 2))
end

households = read_observations(only(filter(contains("Household_obs1"), files)))
println("\nHousehold table: columns ", join(keys(households), ", "))
println("first rows:")
for i in 1:3
    println("  ", households.scenario[i], " run ", households.run[i], " step ", households.step[i], " ",
            households.agent_name[i], ": reservation_wage = ",
            round(households.reservation_wage[i]; digits = 2), ", wage = ", households.wage[i])
end
