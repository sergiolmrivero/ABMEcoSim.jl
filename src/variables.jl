# Variables of scenarios, spaces and agents (EcoSimpy's entityVars and
# probDistributions).
#
# A stochastic variable is described by
#     {"distribution": name, "parameters": dict | list}
# with the names and parameters of numpy.random. The old format, a Python
# expression such as "np.random.uniform(5.0, 15.0)", is also accepted when it
# is a single call with literal arguments: it is parsed (never evaluated).
# The draws use the generator of the simulation (`sim.rng`), so a seed makes
# them reproducible; they are not the same numbers numpy draws.

#################################
### Distributions
#################################

const _DIST_PARAMS = Dict{String,Vector{Pair{String,Any}}}(
    # name => [parameter => default (nothing: required)]
    "normal" => ["loc" => 0.0, "scale" => 1.0],
    "uniform" => ["low" => 0.0, "high" => 1.0],
    "lognormal" => ["mean" => 0.0, "sigma" => 1.0],
    "exponential" => ["scale" => 1.0],
    "beta" => ["a" => nothing, "b" => nothing],
    "gamma" => ["shape" => nothing, "scale" => 1.0],
    "triangular" => ["left" => nothing, "mode" => nothing, "right" => nothing],
    "bernoulli" => ["p" => 0.5],
    "binomial" => ["n" => nothing, "p" => nothing],
    "poisson" => ["lam" => 1.0],
    "randint" => ["low" => nothing, "high" => nothing],
    "choice" => ["a" => nothing, "p" => nothing],
    "multinomial" => ["n" => nothing, "pvals" => nothing],
)

"Names of the distributions of the `var_dist` descriptions."
const DISTRIBUTIONS = sort!(collect(keys(_DIST_PARAMS)))

function _dist_name(name)
    name isa AbstractString || throw(ArgumentError("the distribution name must be a string"))
    n = lowercase(strip(name))
    for prefix in ("np.random.", "numpy.random.", "random.")
        startswith(n, prefix) && (n = n[length(prefix)+1:end])
    end
    haskey(_DIST_PARAMS, n) || throw(ArgumentError("unknown distribution: $name"))
    return n
end

function _dist_args(name, parameters)
    spec = _DIST_PARAMS[name]
    args = Dict{String,Any}()
    if parameters isa AbstractVector
        length(parameters) <= length(spec) ||
            throw(ArgumentError("too many parameters for $name"))
        for (i, value) in enumerate(parameters)
            args[spec[i].first] = value
        end
    elseif parameters isa AbstractDict
        for (k, value) in parameters
            any(p -> p.first == k, spec) || throw(ArgumentError("$name has no parameter $k"))
            args[string(k)] = value
        end
    elseif parameters !== nothing
        throw(ArgumentError("parameters must be a dict or a list"))
    end
    for (k, default) in spec
        haskey(args, k) && continue
        name == "randint" && k == "high" && continue
        name == "choice" && k == "p" && continue
        default === nothing && throw(ArgumentError("$name requires the parameter $k"))
        args[k] = default
    end
    return args
end

"""
    draw(rng, name, parameters)

One value of the distribution `name` (numpy.random names and parameters).
"""
function draw(rng::AbstractRNG, name, parameters=nothing)
    n = _dist_name(name)
    a = _dist_args(n, parameters)
    f(k) = Float64(a[k])
    if n == "normal"
        return rand(rng, Normal(f("loc"), f("scale")))
    elseif n == "uniform"
        return f("low") + (f("high") - f("low")) * rand(rng)
    elseif n == "lognormal"
        return rand(rng, LogNormal(f("mean"), f("sigma")))
    elseif n == "exponential"
        return rand(rng, Exponential(f("scale")))
    elseif n == "beta"
        return rand(rng, Beta(f("a"), f("b")))
    elseif n == "gamma"
        return rand(rng, Gamma(f("shape"), f("scale")))
    elseif n == "triangular"
        return rand(rng, TriangularDist(f("left"), f("right"), f("mode")))
    elseif n == "bernoulli"
        return rand(rng) < f("p")
    elseif n == "binomial"
        return rand(rng, Binomial(Int(a["n"]), f("p")))
    elseif n == "poisson"
        return rand(rng, Poisson(f("lam")))
    elseif n == "randint"
        low, high = Int(a["low"]), get(a, "high", nothing)
        return high === nothing ? rand(rng, 0:low-1) : rand(rng, low:Int(high)-1)
    elseif n == "choice"
        items = a["a"] isa Integer ? collect(0:a["a"]-1) : collect(a["a"])
        p = get(a, "p", nothing)
        return p === nothing ? rand(rng, items) : items[weighted_index(rng, Float64.(p))]
    else # multinomial
        return rand(rng, Multinomial(Int(a["n"]), Float64.(a["pvals"])))
    end
end

"""
    parse_dist_expression(expr) -> Dict

Converts an old-format expression such as `"np.random.uniform(5.0, 15.0)"` or
`"np.random.normal(loc=0, scale=2)"` into a description dict. Only a single
call with literal numeric (or list) arguments is accepted; nothing is
evaluated.
"""
function parse_dist_expression(expr::AbstractString)
    m = match(r"^\s*(?:np\.|numpy\.)?random\.(\w+)\s*\((.*)\)\s*$"s, expr)
    m === nothing && throw(ArgumentError("cannot read the distribution expression: $expr"))
    name = m.captures[1]
    body = strip(m.captures[2])
    positional = Any[]
    named = Dict{String,Any}()
    if !isempty(body)
        jsonish = replace(body, "(" => "[", ")" => "]", "True" => "true", "False" => "false")
        parts = _split_args(jsonish)
        for part in parts
            kv = match(r"^\s*(\w+)\s*=\s*(.+)$"s, part)
            if kv === nothing
                push!(positional, JSON.parse(strip(part)))
            else
                named[kv.captures[1]] = JSON.parse(strip(kv.captures[2]))
            end
        end
    end
    spec = _DIST_PARAMS[_dist_name(name)]
    parameters = Dict{String,Any}(named)
    for (i, value) in enumerate(positional)
        parameters[spec[i].first] = value
    end
    return Dict{String,Any}("distribution" => name, "parameters" => parameters)
end

function _split_args(s)
    parts, depth, start = String[], 0, 1
    for (i, c) in pairs(s)
        c == '[' && (depth += 1)
        c == ']' && (depth -= 1)
        if c == ',' && depth == 0
            push!(parts, s[start:prevind(s, i)])
            start = nextind(s, i)
        end
    end
    push!(parts, s[start:end])
    return filter(!isempty ∘ strip, parts)
end

#################################
### EntityVar
#################################

"""
    EntityVar(name, var_type, var_dist=nothing, value=nothing)

The definition of a variable. A `"stochastic"` variable draws its value from
`var_dist` (a description dict or an expression); any other `var_type`
(`"deterministic"`, the default) has the fixed `value`.
"""
struct EntityVar
    name::String
    stochastic::Bool
    dist::Union{Nothing,Dict{String,Any}}
    value::Any
    observed::Bool
end

function EntityVar(def::AbstractDict)
    name = String(def["var_name"])
    stochastic = get(def, "var_type", "deterministic") == "stochastic"
    value = get(def, "var_value", get(def, "var_init_value", nothing))
    dist = nothing
    if stochastic
        d = get(def, "var_dist", nothing)
        dist = d isa AbstractString ? parse_dist_expression(d) :
               d isa AbstractDict ? Dict{String,Any}(string(k) => v for (k, v) in d) :
               throw(ArgumentError("variable $name: var_dist must be a dict or a string"))
        haskey(dist, "distribution") || throw(ArgumentError("variable $name: var_dist without distribution"))
        _dist_name(dist["distribution"])   # validates the name
    end
    return EntityVar(name, stochastic, dist, value, get(def, "observed", false) == true)
end

"""
    generate_value(rng, var)

A value of the variable: a draw for a stochastic variable, the fixed value
otherwise.
"""
generate_value(rng::AbstractRNG, v::EntityVar) =
    v.stochastic ? draw(rng, v.dist["distribution"], get(v.dist, "parameters", nothing)) : v.value

"`{var_name: EntityVar}` from normalized definitions."
entity_vars(defs::AbstractDict) = (d = JSON.Object{String,EntityVar}();
                                   for (k, v) in defs; d[k] = EntityVar(v); end; d)
