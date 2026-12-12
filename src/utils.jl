# Utilities: immutable component updates, stable seeds and sampling helpers.

#################################
### Immutable component updates
#################################

"""
    setfields(c; field=value, ...)

A copy of the immutable value `c` with some fields replaced (the values are
converted to the field types). It is the way to change an immutable Ark
component:

```julia
f = sim.world[e][Finance]
sim.world[e][Finance] = setfields(f; Deb=f.Deb + 10.0, insolvent=true)
```

The type must have the default positional constructor (no inner constructor).
"""
setfields(c; kwargs...) = _setfields(c, values(kwargs))

@generated function _setfields(c::C, nt::NamedTuple{K}) where {C,K}
    for k in K
        k in fieldnames(C) || return :(throw(ArgumentError(
            string($(QuoteNode(k)), " is not a field of ", $(QuoteNode(nameof(C)))))))
    end
    args = [k in K ? :(convert($(fieldtype(C, k)), nt.$k)) : :(getfield(c, $(QuoteNode(k))))
            for k in fieldnames(C)]
    return :($C($(args...)))
end

"""
    setfield(c, name::Symbol, value)

`setfields` with a field name known only at run time (slower; used when the
engine sets the variables of `scenarios.json`).
"""
function setfield(c::C, name::Symbol, value) where {C}
    vals = ntuple(fieldcount(C)) do i
        fieldname(C, i) === name ? convert(fieldtype(C, i), value) : getfield(c, i)
    end
    return C(vals...)
end

"""
    component(sim, entity, C)

The component `C` of an entity (a shortcut of `get_components`).
"""
@inline component(world::World, e::Entity, ::Type{C}) where {C} = get_components(world, e, (C,))[1]

"""
    modify!(f, world, entity, C)

Replaces the component `C` of `entity` by `f(old)`. Returns the new value.

```julia
modify!(world, e, Deposits) do d
    Deposits(d.deposits + amount)
end
```
"""
@inline function modify!(f::F, world::World, e::Entity, ::Type{C}) where {F,C}
    new = f(get_components(world, e, (C,))[1])::C
    set_components!(world, e, (new,))
    return new
end

#################################
### Stable seeds
#################################

# FNV-1a (64 bits): stable across Julia versions and platforms (Base.hash is not)
function _fnv1a(h::UInt64, data)
    for byte in codeunits(string(data))
        h = (h ⊻ UInt64(byte)) * 0x00000100000001b3
    end
    return h
end

# SplitMix64 finalizer
function _mix64(x::UInt64)
    x = (x ⊻ (x >> 30)) * 0xbf58476d1ce4e5b9
    x = (x ⊻ (x >> 27)) * 0x94d049bb133111eb
    return x ⊻ (x >> 31)
end

"""
    derived_seed(seed, parts...)

A seed derived from `seed` and the parts (e.g. the scenario name and the run
number): the same arguments give the same seed, in any process or thread.
"""
function derived_seed(seed::Integer, parts...)
    h = 0xcbf29ce484222325 ⊻ _mix64(UInt64(seed % UInt64))
    for part in parts
        h = _fnv1a(h, length(string(part)))   # length prefix: ("ab","c") != ("a","bc")
        h = _fnv1a(h, part)
    end
    return _mix64(h)
end

#################################
### Sampling helpers (numpy/random equivalents)
#################################

"""
    sample_without_replacement(rng, v, k)

`k` distinct elements of `v` in random order (Python's `random.sample`).
"""
function sample_without_replacement(rng::AbstractRNG, v::AbstractVector, k::Integer)
    n = length(v)
    0 <= k <= n || throw(ArgumentError("sample larger than population"))
    idx = collect(1:n)
    for i in 1:k                      # partial Fisher-Yates
        j = rand(rng, i:n)
        idx[i], idx[j] = idx[j], idx[i]
    end
    return v[idx[1:k]]
end

"""
    weighted_index(rng, weights)

An index drawn with probabilities proportional to `weights` (numpy's
`choice(len(w), p=w)`).
"""
function weighted_index(rng::AbstractRNG, weights::AbstractVector{<:Real})
    total = sum(weights)
    total > 0 || throw(ArgumentError("weights must have a positive sum"))
    u = rand(rng) * total
    acc = 0.0
    for (i, w) in enumerate(weights)
        acc += w
        u < acc && return i
    end
    return lastindex(weights)
end
