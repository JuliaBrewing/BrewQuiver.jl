# Computing a quiver: the nodes are evaluated in topological order, each gathering its
# initial contents and what its incoming arrows bring, and passing them along its arrows.

"""
    NodeResult

The result of a node in a brew: its `contents` (the initial contents and all that arrived)
and the `leftover`, what no arrow took (spent grain, trub, yeast cake, the products).
"""
struct NodeResult
    contents::Contents
    leftover::Contents
end

"""
    ArrowResult

The result of an arrow in a brew: the contents it `moved` to its destination and what it
`released` from the quiver, a NamedTuple `(water, co2, heat)` (see [`released`](@ref)).
"""
struct ArrowResult
    moved::Contents
    released::Released
end
ArrowResult(moved::Contents) = ArrowResult(moved, released_nothing())

"""
    Models(; gravity, bitterness, color, abv, refractometer)
    Models(models::NamedTuple)

The models of BrewingFormulas a brew computes with, each defaulting to the one in
`DEFAULT_MODELS`: the equivalence between sugar content and specific gravity, and the models
of bitterness, colour, alcohol by volume and refractometer readings.

A set of models is one type whatever the models in it, so a brew with other models is the
same code, compiled once (see "WebAssembly" in CONTRIBUTING.md). Reading one of its fields
gives the model behind its abstract type, so a call on it goes through the closed sets of
`src/closed.jl`.

```jldoctest
julia> Models((bitterness = Rager(),)).bitterness
Rager()

julia> Models((bitterness = Rager(),)) == Models(; bitterness = Rager())
true
```
"""
struct Models
    gravity::GravityModel
    bitterness::BitternessModel
    color::ColorModel
    abv::ABVModel
    refractometer::RefractometerModel
end
Models(; gravity = DEFAULT_MODELS.gravity, bitterness = DEFAULT_MODELS.bitterness,
       color = DEFAULT_MODELS.color, abv = DEFAULT_MODELS.abv,
       refractometer = DEFAULT_MODELS.refractometer) =
    Models(gravity, bitterness, color, abv, refractometer)
function Models(m::NamedTuple)
    for k in keys(m)
        k in (:gravity, :bitterness, :color, :abv, :refractometer) ||
            _fail(() -> "there are no models of $k: gravity, bitterness, color, abv, refractometer")
    end
    ms = merge(DEFAULT_MODELS, m)
    return Models(ms.gravity, ms.bitterness, ms.color, ms.abv, ms.refractometer)
end
Models(m::Models) = m

# the name of each model of BrewingFormulas, by its type, so that it is resolved when the
# code is compiled (a lookup by the type of a value at run time is not in the WebAssembly
# build); read it through the closed sets of `src/closed.jl`
for M in (SugarGravityQuad, SugarGravity, Tinseth, Rager, Morey, Daniels, Mosher,
          DrueyDaniels, DrueyNoonan, Balling, SimpleABV, TerrillCubic, TerrillLinear)
    @eval _model_name(::$M) = $(string(nameof(M)))
end
_model_name(m) = string(nameof(typeof(m)))      # another model (natively)
Base.:(==)(a::Models, b::Models) =
    a.gravity == b.gravity && a.bitterness == b.bitterness && a.color == b.color &&
    a.abv == b.abv && a.refractometer == b.refractometer

"""
    BrewResult

The result of [`brew`](@ref): `res[label]` is the [`Contents`](@ref) of a node,
`res[source => destination]` the [`ArrowResult`](@ref)s of the arrows between two nodes, in
their order. See also [`leftover`](@ref), [`leftovers`](@ref), [`released`](@ref) and
[`products`](@ref).
"""
struct BrewResult
    nodes::Dict{Symbol, NodeResult}
    arrows::Dict{Tuple{Symbol, Symbol}, Vector{ArrowResult}}
    order::Vector{Symbol}
    vessels::Dict{Symbol, Union{Nothing, Symbol}}
    models::Models
end

Base.getindex(r::BrewResult, label::Symbol) = r.nodes[label].contents
Base.getindex(r::BrewResult, e::Pair{Symbol, Symbol}) = r.arrows[(e.first, e.second)]
Base.keys(r::BrewResult) = r.order

"""
    leftover(res::BrewResult, label)

What was left in the node `label`, taken by no arrow.
"""
leftover(r::BrewResult, label::Symbol) = r.nodes[label].leftover

"""
    leftovers(res::BrewResult)

The nonempty leftovers of all the nodes, as a `Dict` from label to contents: with what the
arrows released (see [`released`](@ref)), they account for all the initial contents.
"""
leftovers(r::BrewResult) =
    Dict(n => r.nodes[n].leftover for n in r.order if !iszero(r.nodes[n].leftover))

"""
    released(res::BrewResult)

The total released from the quiver by its arrows, as a NamedTuple `(water, co2, heat)`: the
masses of water evaporated and of CO₂ escaped (net of the CO₂ taken in by forced
carbonation), and the heat given off to the environment by the transformations (negative
when they take it in, to heat a mash or a boil), with what they release.

With the [`leftovers`](@ref), they account for all the initial contents: the initial total
mass is the mass left plus `water + co2`, and the initial [`heat`](@ref) is the heat left
plus `heat`.
"""
function released(r::BrewResult)
    w, c, h = 0.0u"kg", 0.0u"kg", 0.0u"kJ"
    for v in values(r.arrows), a in v
        w += a.released.water
        c += a.released.co2
        h += a.released.heat
    end
    return (water = w, co2 = c, heat = h)
end

"""
    rest_temperatures(res::BrewResult, q::Quiver)

The temperatures of the mash rests of `q`, as a vector of NamedTuples `(node, mixed, rest)`
in the order of the brew: for each [`MashRest`](@ref) from the node `node`, the temperature
`mixed` that its contents reach by the mixing alone (of the strike water and the grain, of
an infusion or of a decoction with the mash), before the rest brings them to its own
`temperature`, `rest`.
"""
function rest_temperatures(r::BrewResult, q::Quiver)
    out = @NamedTuple{node::Symbol, mixed::CQ, rest::CQ}[]
    for n in r.order, (_, _, a) in _outgoing(q, n)
        a isa MashRest && push!(out, (node = n, mixed = temperature(r[n]), rest = a.temperature))
    end
    return out
end

"""
    products(res::BrewResult, q::Quiver)

The contents of the nodes with no arrows leaving them, as a `Dict` from label to contents.
"""
products(r::BrewResult, q::Quiver) =
    Dict(n => r[n] for n in r.order if isempty(successors(q, n)))

"""
    brew(q::Quiver; models = (;))

Computes all the nodes and arrows of `q`, in topological order, with the models of
BrewingFormulas in `models` (a NamedTuple overriding BrewingFormulas' `DEFAULT_MODELS`, e.g.
`(bitterness = Rager(), color = Daniels())`). Returns a [`BrewResult`](@ref).
"""
function brew(q::Quiver; models = (;))
    ms = Models(models)
    order = nodes(q)
    res = BrewResult(Dict{Symbol, NodeResult}(), Dict{Tuple{Symbol, Symbol}, Vector{ArrowResult}}(),
                     order, Dict{Symbol, Union{Nothing, Symbol}}(n => vessel(q, n) for n in order),
                     ms)
    for label in order
        _brew_node!(res, q, label)
    end
    return res
end

"""
    rebrew!(res::BrewResult, q::Quiver, label)

Updates `res` after a change of the node `label` of `q` (its initial contents) or of the
arrows leaving it, recomputing only `label` and the nodes downstream of it.

Other changes of the structure of `q` since `res` was computed are detected and recomputed
too: the nodes added, the sources and destinations of the arrows removed (by
[`disconnect!`](@ref) or [`remove!`](@ref)), and the sources of new arrows. Changes of
existing arrows are not detected, so give the label of their source.
"""
function rebrew!(res::BrewResult, q::Quiver, label::Symbol)
    haskey(q, label) || throw(ArgumentError("there is no node labelled :$label"))
    changed = Set([label])
    # nodes removed from the quiver
    for n in collect(keys(res.nodes))
        haskey(q, n) || delete!(res.nodes, n)
    end
    # arrows removed: drop their results, and recompute their sources (what is left in a
    # node changes) and destinations
    for (s, d) in collect(keys(res.arrows))
        if !(haskey(q, s) && haskey(q, d) && haskey(q.graph, s, d))
            delete!(res.arrows, (s, d))
            haskey(q, s) && push!(changed, s)
            haskey(q, d) && push!(changed, d)
        end
    end
    order = nodes(q)
    for n in order
        # nodes added
        haskey(res.nodes, n) || push!(changed, n)
        # arrows added: recompute their sources
        for d in outneighbor_labels(q.graph, n)
            a = get(res.arrows, (n, d), nothing)
            (a === nothing || length(a) != length(q[n => d])) && push!(changed, n)
        end
    end
    resize!(res.order, length(order))
    copyto!(res.order, order)
    empty!(res.vessels)
    for n in order
        res.vessels[n] = vessel(q, n)
    end
    stale = Set{Symbol}()
    for n in changed
        union!(stale, descendants(q, n))
    end
    for n in order
        n in stale && _brew_node!(res, q, n)
    end
    return res
end

function _brew_node!(res::BrewResult, q::Quiver, label::Symbol)
    contents = q[label].initial
    for s in inneighbor_labels(q.graph, label)
        rs = get(res.arrows, (s, label), nothing)
        rs === nothing && error("missing the arrows from :$s to :$label")
        for r in rs
            contents += r.moved
        end
    end
    results, left = _pass(q, label, contents, res.models)
    for d in outneighbor_labels(q.graph, label)
        res.arrows[(label, d)] = [results[(d, i)] for i in eachindex(q[label => d])]
    end
    res.nodes[label] = NodeResult(contents, left)
    return res
end

# pass the contents of a node along its arrows; returns the results of the arrows, by
# (destination, index), and the leftover
_pass(q, label, c::Contents, models) =
    _on_gravity(e -> _pass(q, label, c, models, e), models.gravity)

function _pass(q, label, c::Contents, models, eq)
    ves = _equipment_of(q, label)
    outs = Tuple{Symbol, Int, AbstractArrow}[]
    for (d, i, a) in _outgoing(q, label)
        push!(outs, (d, i, _resolve(a, ves)))
    end
    results = Dict{Tuple{Symbol, Int}, ArrowResult}()
    # a transformation takes everything
    if length(outs) == 1
        d, i, t = outs[1]
        if t isa AbstractTransformation
            new, rel = _on_transformation(x -> transform(x, c, models), t)
            # the heat given off, with what was released
            results[(d, i)] = ArrowResult(new, _released(rel.water, rel.co2, heat(c) - heat(new)))
            return results, zero(Contents)
        end
    end
    # transfers of amounts: uniform parts of the contents
    taken = 0.0
    for (d, i, a) in outs
        a isa Transfer || continue
        f = _fraction_of(a.amount, c, eq)
        f === nothing && continue
        results[(d, i)] = ArrowResult(_with_timing(f * c, a.timing))
        taken += f
    end
    taken ≤ 1 + 1e-9 || throw(ArgumentError(
        "the transfers from :$label take $(round(100taken; digits = 1))% of its contents"))
    # (all taken, up to rounding errors: nothing is left)
    rest = taken ≥ 1 - 1e-12 ? zero(Contents) : (1 - taken) * c
    # the drain
    for (d, i, a) in outs
        a isa Drain || continue
        drained, rest = _drain(a, rest, eq)
        results[(d, i)] = ArrowResult(drained)
    end
    # transfers of the rest
    others = Tuple{Symbol, Int, Transfer}[]
    for (d, i, a) in outs
        a isa Transfer && a.amount === nothing && push!(others, (d, i, a))
    end
    isempty(others) && return results, rest
    for (d, i, a) in others
        results[(d, i)] = ArrowResult(_with_timing((1 / length(others)) * rest, a.timing))
    end
    return results, zero(Contents)
end

"""
    overfilled(res::BrewResult, q::Quiver)

The nodes whose contents exceed the capacity of their [`Vessel`](@ref), as a vector of
NamedTuples `(node, vessel, volume, capacity)`. The volume of a mash includes the grain it
displaces (see `mash_volume`); volumes are at 20 °C.
"""
function overfilled(res::BrewResult, q::Quiver)
    out = @NamedTuple{node::Symbol, vessel::Symbol, volume::LQ, capacity::LQ}[]
    for n in res.order
        v = _equipment_of(q, n)
        (v === nothing || v.capacity === nothing) && continue
        c = res[n]
        vol = _on_gravity(e -> uconvert(u"L", mash_volume(volume(c; eq = e), grist(c))),
                          res.models.gravity)
        vol > v.capacity && push!(out, (node = n, vessel = vessel(q, n), volume = vol,
                                        capacity = v.capacity))
    end
    return out
end
