# The model specification: what EcoSimpy finds by name in agents.py and
# spaces.py, declared explicitly in Julia.
#
# An agent type is a *tag* component (an empty struct, e.g. `struct Firm end`)
# plus the prototype values of its components. The variables of
# `scenarios.json` (agents_init) are bound to component fields by name.

#################################
### Abstract types and hooks of the model
#################################

"""
    AbstractSpace

Supertype of the spaces of a model (EcoSimpy's `Space`). A space is a mutable
struct with a zero-argument constructor; its fields are its variables
(`spaces_init` of `scenarios.json` sets them by name). Each space is also an
Ark resource of the world, so `get_resource(sim.world, MySpace)` returns it
(type-stable) when the model has a single space of that type.

Hooks (all optional): [`start_run!`](@ref), [`update!`](@ref),
[`observe_value`](@ref), [`set_space_var!`](@ref).
"""
abstract type AbstractSpace end

"""
    AbstractSystem

Supertype of the systems: the behavior of the model, written as functions
over Ark queries. Hooks: [`initialize!`](@ref) (start of each run),
[`update!`](@ref) (each tick of the schedule) and [`finalize!`](@ref) (end of
each run).
"""
abstract type AbstractSystem end

"""
    initialize!(system, sim)

Start of a run (after the variables of the agents are drawn). Default: nothing.
"""
initialize!(::Any, sim) = nothing

"""
    update!(system_or_space, sim)

One tick: the system acts on its queries, or the space updates (EcoSimpy's
`Space.update`). Default: nothing.
"""
update!(::Any, sim) = nothing

"""
    finalize!(system, sim)

End of a run. Default: nothing.
"""
finalize!(::Any, sim) = nothing

"""
    start_run!(space, sim)

Start of a run, for a space (e.g. to reset its state). Default: nothing.
"""
start_run!(::Any, sim) = nothing

"""
    agent_step!(tag, sim, entity)

The behavior of one agent in a tick, for models written agent by agent (as
EcoSimpy's `step()`): dispatched on the tag of the agent's type by the
[`AgentSteps`](@ref) system. Default: nothing.
"""
agent_step!(::Any, sim, e) = nothing

"""
    observe_value(space, name::String)

The value of the observed variable `name` of a space. Default: the field
`name` (`nothing`, an empty cell, if there is none). Override it for
variables that are not fields (e.g. kept in a dict).
"""
observe_value(space, name::String) =
    hasproperty(space, Symbol(name)) ? getproperty(space, Symbol(name)) : nothing

"""
    set_space_var!(space, name::String, value)

Sets a variable of `spaces_init` in a space. Default: the field `name`
(converted to the field type); a variable without a field prints a message.
"""
function set_space_var!(space, name::String, value)
    s = Symbol(name)
    if hasfield(typeof(space), s)
        setfield!(space, s, convert(fieldtype(typeof(space), s), value))
    else
        println("Space $(nameof(typeof(space))) has no variable $name (spec.jl)")
    end
    return nothing
end

#################################
### Framework components
#################################

"""
    AgentInfo(type, population, number)

Framework component of every agent: the index of its agent type, of its
population (`agents` of `model.json`) and its number in the population (the
agent's name is `<agent_prefix>_<number>`).
"""
struct AgentInfo
    type::Int32
    population::Int32
    number::Int32
end

"""
    RoleOf

Relation component of every agent: its target is the entity that represents
the agent's role (`agent_role`), so a role is selected with
`Query(world, comps; with=(RoleOf => role_entity(sim, "Firm", "producer"),))`.
"""
struct RoleOf end

"""
    AgentRNG(rng)

Component with the random generator of an agent (`ModelSpec(agent_rng=true)`).
Its stream depends only on the seed, the agent name, the scenario and the
run, not on the order of execution: use it in parallel systems.
"""
struct AgentRNG
    rng::Xoshiro
end

#################################
### Variable bindings
#################################

"""
    Binding

How an observed or initialized variable maps to a component: the component
type, a getter `component -> value` and an optional setter
`(component, value) -> new component`.
"""
struct Binding
    component::Type
    getter::Any
    setter::Any
end

field_binding(C::Type, field::Symbol) =
    Binding(C, c -> getfield(c, field), (c, v) -> setfield(c, field, v))

#################################
### Agent types and the model spec
#################################

struct AgentTypeSpec
    name::String
    tag::Any
    components::Vector{Any}
    bindings::Dict{String,Binding}
end

"""
    ModelSpec(; agent_rng=false, storage=Dict())

The definition of a model in Julia: agent types (tags and components), space
types, systems, the type of the typed scenario parameters, the hooks of
the runs and the Ark observers of events (`on_event!`). `storage` maps a component type to an Ark storage
(`Storage{Vector}` or `Storage{StructArray}`); the default is `StructArray`
for immutable components with fields and `Vector` for the others.
"""
mutable struct ModelSpec
    agent_types::Vector{AgentTypeSpec}
    space_types::Dict{String,Type}
    systems::Vector{Any}
    params_type::Union{Nothing,Type}
    extra_components::Vector{Type}
    storage::Dict{Type,Type}
    agent_rng::Bool
    on_run_start::Vector{Any}
    on_run_end::Vector{Any}
    on_scenario_start::Vector{Any}
    observers::Vector{Any}
end

ModelSpec(; agent_rng::Bool=false, storage=Dict{Type,Type}()) =
    ModelSpec(AgentTypeSpec[], Dict{String,Type}(), Any[], nothing, Type[],
              Dict{Type,Type}(storage), agent_rng, Any[], Any[], Any[], Any[])

"""
    agent_type!(spec, Tag, components...; name=string(nameof(Tag)))

Declares an agent type: `Tag` is an empty struct that marks the agents of the
type (`agent_type` of `model.json` is `name`), and `components` are the
prototype values of its other components. Each agent gets a copy of the
prototypes (a deep copy for components that hold mutable containers).
"""
function agent_type!(spec::ModelSpec, tag::Type, components...; name::AbstractString=string(nameof(tag)))
    fieldcount(tag) == 0 || throw(ArgumentError("the tag of an agent type must be an empty struct"))
    any(t -> t.name == name, spec.agent_types) && throw(ArgumentError("agent type $name already declared"))
    push!(spec.agent_types, AgentTypeSpec(String(name), tag(), collect(Any, components), Dict{String,Binding}()))
    return spec
end

function _agent_type_spec(spec::ModelSpec, tag_or_name)
    name = tag_or_name isa Type ? string(nameof(tag_or_name)) : string(tag_or_name)
    i = findfirst(t -> t.name == name || nameof(typeof(t.tag)) == Symbol(name), spec.agent_types)
    i === nothing && throw(ArgumentError("unknown agent type $name"))
    return spec.agent_types[i]
end

"""
    bind!(spec, Tag, var_name, C, field::Symbol)
    bind!(spec, Tag, var_name, C, getter[, setter])

Binds a variable of `scenarios.json` (initial value, observation) to a
component of the agents of `Tag`: to a field with another name, or to a
function of the component (read-only unless a setter
`(component, value) -> new component` is given).

```julia
bind!(spec, CGFirm, "NW", Deposits, :deposits)
bind!(spec, CGFirm, "K", Machines, m -> capacity(m))
```
"""
function bind!(spec::ModelSpec, tag, var::AbstractString, C::Type, field::Symbol)
    hasfield(C, field) || throw(ArgumentError("$C has no field $field"))
    _agent_type_spec(spec, tag).bindings[String(var)] = field_binding(C, field)
    return spec
end

function bind!(spec::ModelSpec, tag, var::AbstractString, C::Type, getter, setter=nothing)
    _agent_type_spec(spec, tag).bindings[String(var)] = Binding(C, getter, setter)
    return spec
end

"""
    space_type!(spec, T; name=string(nameof(T)))

Declares a space type (`space_type` of `model.json`). `T` is a subtype of
[`AbstractSpace`](@ref) with a zero-argument constructor.
"""
function space_type!(spec::ModelSpec, T::Type; name::AbstractString=string(nameof(T)))
    T <: AbstractSpace || throw(ArgumentError("$T is not a subtype of AbstractSpace"))
    spec.space_types[String(name)] = T
    return spec
end

"""
    system!(spec, systems...)

Adds systems, executed in this order at each tick (`SystemSchedule`, or
`EventSchedule` with ticks).
"""
system!(spec::ModelSpec, systems...) = (append!(spec.systems, systems); spec)

"""
    params_type!(spec, T)

The scenario parameters and variables as a typed struct: at the start of each
scenario `T` is built from the values with the names of its fields and set
as an Ark resource (`get_resource(sim.world, T)`), so systems read the
parameters without type instability.
"""
params_type!(spec::ModelSpec, T::Type) = (spec.params_type = T; spec)

"Extra component types of the world (e.g. components added during a run)."
components!(spec::ModelSpec, types::Type...) = (append!(spec.extra_components, types); spec)

"`f(sim)` at the start of each run, after the spaces' `start_run!` and the systems' `initialize!`."
on_run_start!(f, spec::ModelSpec) = (push!(spec.on_run_start, f); spec)
"`f(sim)` at the end of each run."
on_run_end!(f, spec::ModelSpec) = (push!(spec.on_run_end, f); spec)
"`f(sim)` at the start of each scenario, after its variables are drawn."
on_scenario_start!(f, spec::ModelSpec) = (push!(spec.on_scenario_start, f); spec)

#################################
### World construction
#################################

function _component_types(spec::ModelSpec)
    types = Type[AgentInfo]
    spec.agent_rng && push!(types, AgentRNG)
    for t in spec.agent_types
        push!(types, typeof(t.tag))
        for c in t.components
            push!(types, typeof(c))
        end
    end
    append!(types, spec.extra_components)
    return unique(types)
end

function _storage_of(spec::ModelSpec, T::Type)
    haskey(spec.storage, T) && return spec.storage[T]
    return (!ismutabletype(T) && fieldcount(T) > 0) ? Storage{StructArray} : Storage{Vector}
end

function build_world(spec::ModelSpec; initial_capacity::Int=128)
    args = Any[T => _storage_of(spec, T) for T in _component_types(spec)]
    push!(args, Relation{RoleOf})
    return World(args...; initial_capacity=initial_capacity)
end

#################################
### Bindings of an agent type
#################################

"""
    resolve_binding(type_spec, var) -> Union{Binding,Nothing}

The explicit binding of `var`, or the field with that name in one of the
components of the type. An ambiguous name (a field of several components)
raises an error.
"""
function resolve_binding(t::AgentTypeSpec, var::String)
    haskey(t.bindings, var) && return t.bindings[var]
    s = Symbol(var)
    found = [typeof(c) for c in t.components if hasfield(typeof(c), s)]
    length(found) > 1 && throw(ArgumentError(
        "variable $var of $(t.name) is a field of several components $(found): use bind!"))
    return isempty(found) ? nothing : field_binding(found[1], s)
end

_fresh(c) = isbits(c) ? c : deepcopy(c)
