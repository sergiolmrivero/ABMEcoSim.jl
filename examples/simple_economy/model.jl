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
