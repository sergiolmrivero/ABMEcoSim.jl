# Application files: config.json, model.json and scenarios.json.
#
# The same files as EcoSimpy, in both formats (old: lists of definitions; new:
# dicts keyed by name). Every reader normalizes to the new format; the
# normalization functions are idempotent (see EcoSimpy's modelFormat.py and
# scenarioFormat.py).

"Ordered dict used for every normalized definition (keeps the order of the files)."
const ODict = JSON.Object{String,Any}

"Role of the agents without `agent_role`."
const DEFAULT_ROLE = "default"

_odict(pairs...) = (d = ODict(); for (k, v) in pairs; d[k] = v; end; d)
_copy(d::AbstractDict) = (o = ODict(); for (k, v) in d; o[string(k)] = v; end; o)
_isempty_def(x) = x === nothing || (x isa AbstractVector && isempty(x)) ||
                  (x isa AbstractDict && isempty(x))

#################################
### config.json
#################################

"""
    read_json(path)

Reads a JSON file (ordered dicts). Raises `SystemError` if it does not exist.
"""
read_json(path::AbstractString) = JSON.parsefile(path)

"""
    make_config_json(target_dir=pwd()) -> Bool

Writes `config.json` in `target_dir` with the absolute paths of the
application (as EcoSimpy's `make_config_json`), and creates `runs/` and
`results/`. Returns `false` if the directory does not exist.
"""
function make_config_json(target_dir::AbstractString=pwd())
    if !isdir(target_dir)
        println("Directory $target_dir does not exist (config.jl)")
        return false
    end
    app = abspath(target_dir)
    sep = Base.Filesystem.path_separator
    dir(name) = joinpath(app, name) * sep
    for folder in ("runs", "results")
        mkpath(joinpath(app, folder))
    end
    config = _odict(
        "Description" => "Configuration file for ABMEcoSim.jl simulation",
        "License" => "GPL-3.0",
        "paths" => _odict("app" => app * sep, "runs" => dir("runs"),
                          "results" => dir("results"), "analisys" => dir("analisys"),
                          "models" => dir("models"), "scenarios" => dir("scenarios")))
    open(joinpath(app, "config.json"), "w") do io
        JSON.json(io, config; pretty=true)
    end
    return true
end

#################################
### model.json
#################################

function normalize_simulation_parameters(parameters)
    _isempty_def(parameters) && return ODict()
    parameters isa AbstractDict && return _copy(parameters)
    return _odict((p["parameter_name"] => p["parameter_value"] for p in parameters)...)
end

"""
    normalize_named(defs, name_key)

`{name: def}` from a list of definitions that carry their name in
`name_key`, or from a dict. Each returned definition also carries its name.
"""
function normalize_named(defs, name_key::String)
    out = ODict()
    _isempty_def(defs) && return out
    if defs isa AbstractDict
        for (name, def) in defs
            d = _copy(def)
            d[name_key] = name
            out[name] = d
        end
        return out
    end
    for def in defs
        name = def[name_key]
        haskey(out, name) && println("$name is defined more than once; the last definition is used (config.jl)")
        out[name] = _copy(def)
    end
    return out
end

"""
    normalize_agent_spaces(spaces) -> Vector{String}

The names of the spaces an agent enters, from `{"Market": true}`, a list or
a single name. Entries set to false are skipped.
"""
function normalize_agent_spaces(spaces)
    spaces === nothing && return String[]
    spaces isa AbstractString && return [String(spaces)]
    spaces isa AbstractDict && return [String(k) for (k, v) in spaces if v == true]
    return [String(s) for s in spaces]
end

function normalize_agent_def(def, prefix=nothing)
    d = _copy(def)
    prefix = something(prefix, get(d, "agent_prefix", nothing), get(d, "agent_type", nothing))
    d["agent_prefix"] = prefix
    d["agent_type"] = get(d, "agent_type", prefix)
    d["agent_role"] = something(get(d, "agent_role", nothing), DEFAULT_ROLE)
    d["agent_spaces"] = normalize_agent_spaces(get(d, "agent_spaces", nothing))
    d["no_of_agents"] = Int(get(d, "no_of_agents", 0))
    d["has_observer"] = get(d, "has_observer", false) == true
    return d
end

function normalize_agents(defs)
    named = normalize_named(defs, "agent_prefix")
    out = ODict()
    for (prefix, def) in named
        out[prefix] = normalize_agent_def(def, prefix)
    end
    return out
end

function normalize_spaces(defs)
    out = normalize_named(defs, "space_name")
    for (name, def) in out
        def["space_type"] = get(def, "space_type", name)
        def["has_observer"] = get(def, "has_observer", false) == true
    end
    return out
end

"""
    normalize_model_defs(model) -> ODict

The whole `model.json`, normalized (`agents_classes` is dropped).
"""
function normalize_model_defs(model::AbstractDict)
    out = _copy(model)
    delete!(out, "agents_classes")
    out["simulation_parameters"] = normalize_simulation_parameters(get(model, "simulation_parameters", nothing))
    schedule = get(model, "schedule", nothing)
    if schedule isa AbstractDict && haskey(schedule, "schedule_type")
        schedule = [merge(_copy(schedule), _odict("schedule_name" => get(schedule, "schedule_name", "Schedule")))]
    end
    out["schedule"] = normalize_named(schedule, "schedule_name")
    out["spaces"] = normalize_spaces(get(model, "spaces", nothing))
    out["agents"] = normalize_agents(get(model, "agents", nothing))
    return out
end

#################################
### scenarios.json
#################################

function normalize_parameters(parameters)
    _isempty_def(parameters) && return ODict()
    parameters isa AbstractDict && return _copy(parameters)
    return _odict((p["parameter_name"] => p["parameter_value"] for p in parameters)...)
end

function normalize_vars(vars, owner="")
    out = ODict()
    _isempty_def(vars) && return out
    if vars isa AbstractDict
        for (name, var) in vars
            d = _copy(var)
            d["var_name"] = name
            out[name] = d
        end
    else
        for var in vars
            name = var["var_name"]
            haskey(out, name) && println("Variable $name is defined more than once for $owner; the last definition is used (config.jl)")
            out[name] = _copy(var)
        end
    end
    return out
end

function normalize_entities_init(init)
    out = ODict()
    _isempty_def(init) && return out
    # a plain list of variables (old scenario_variables): a single group
    init isa AbstractVector && (init = _odict("Scenario" => init))
    for (entity, vars) in init
        out[entity] = normalize_vars(vars, entity)
    end
    return out
end

function normalize_scenario(def)
    return _odict(
        "scenario_type" => get(def, "scenario_type", "Scenario"),
        "scenario_parameters" => normalize_parameters(get(def, "scenario_parameters", nothing)),
        "scenario_variables" => normalize_entities_init(get(def, "scenario_variables", nothing)),
        "spaces_init" => normalize_entities_init(get(def, "spaces_init", nothing)),
        "agents_init" => normalize_entities_init(get(def, "agents_init", nothing)))
end

function normalize_scenarios(scenarios)
    out = ODict()
    _isempty_def(scenarios) && return out
    if scenarios isa AbstractDict
        for (name, def) in scenarios
            out[name] = normalize_scenario(def)
        end
    else
        for def in scenarios
            name = def["scenario_name"]
            haskey(out, name) && println("Scenario $name is defined more than once; the last definition is used (config.jl)")
            out[name] = normalize_scenario(def)
        end
    end
    return out
end

"""
    normalize_scenarios_defs(defs) -> ODict

The whole `scenarios.json`, normalized.
"""
function normalize_scenarios_defs(defs::AbstractDict)
    out = _copy(defs)
    out["scenarios"] = normalize_scenarios(get(defs, "scenarios", nothing))
    return out
end
