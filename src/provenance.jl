# Provenance: which part of each node, and of each lot, serves a product of the quiver.
#
# The share of a node in a product is the fraction of its contents that goes into making the
# product. It follows the liquid: an arrow carries the fraction of the liquid of its node
# that it moves (all of it, for a transformation), and since the liquid of a node is
# uniform, that fraction is the same for its water, its extract or its bitterness. What a
# node leaves behind (spent grain, trub, yeast cake) is waste, allocated to the products
# its other arrows serve, so the share of a node is the mean of the shares of its
# destinations weighted by those fractions. The share of a lot is not normalized: what
# remains on the shelf is not used.

# the fraction of the contents `c` of a node moved by an arrow (`moved`): of its liquid, or
# else of its mass, or else of its counts
function _moved_fraction(moved::Contents, c::Contents)
    l = total_mass(c.liquid)
    l > 0u"kg" && return float(uconvert(NoUnits, total_mass(moved.liquid) / l))
    m = total_mass(c)
    m > 0u"kg" && return float(uconvert(NoUnits, total_mass(moved) / m))
    counts(x) = sum((s.amount for s in x.solids if s isa Addition && s.amount isa Float64); init = 0.0)
    n = counts(c)
    return n > 0 ? counts(moved) / n : 0.0
end

_issource(q, n) = isempty(predecessors(q, n))

"""
    attribution(res::BrewResult, q::Quiver, product) -> Dict{Symbol, Float64}

The share of each node of `q` in the `product` (a node): the fraction of its contents that
goes into making the product, following the liquid along the arrows. What a node leaves
behind (spent grain, trub, yeast cake, the beer left in a tank) is allocated to the
products its other arrows serve. For a lot (a node without predecessors), the share is the
fraction of the lot used for the product: what remains on the shelf is not allocated.

The shares of a lot in all the products of `q` add up to the fraction of the lot used,
unless some of it only reaches nodes whose contents are all left behind.
"""
function attribution(res::BrewResult, q::Quiver, product::Symbol)
    haskey(q, product) || throw(ArgumentError("there is no node labelled :$product"))
    a = Dict{Symbol, Float64}()
    for n in Iterators.reverse(res.order)
        if n === product
            a[n] = 1.0
            continue
        end
        num, den = 0.0, 0.0
        c = res[n]
        for d in successors(q, n), r in res[n => d]
            f = r.moved
            # (a transformation takes all the contents)
            w = length(_outgoing(q, n)) == 1 && only(_outgoing(q, n))[3] isa AbstractTransformation ?
                1.0 : _moved_fraction(f, c)
            num += w * get(a, d, 0.0)
            den += w
        end
        a[n] = _issource(q, n) ? num : (den > 0 ? num / den : 0.0)
    end
    return a
end

"""
    shares(res::BrewResult, q::Quiver, product) -> Dict{Symbol, Float64}

The share of each lot (a node without predecessors: an ingredient, the water) used for the
`product`, for the lots with a positive share. See [`attribution`](@ref).
"""
shares(res::BrewResult, q::Quiver, product::Symbol) =
    Dict(n => s for (n, s) in attribution(res, q, product) if _issource(q, n) && s > 0)

# Contributions: how much of the extract, of the colour and of the bitterness of a product
# comes from each lot.
#
# A share says how much of a lot was used; a contribution says what that part of it gave.
# Both are linear, so a contribution is followed in two steps. What a lot releases into a
# liquid is recorded where it happens: the extract and the colour units a fermentable gives
# when it dissolves, the iso-alpha acids a hop gives in a boil, and what the liquid of a lot
# already holds. How much of it reaches the product is the fraction of the liquid of the node
# it was released into that flows, arrow by arrow, into the product (`_reach`) — not the
# share of `attribution`, which also allocates what is left behind and is normalized.
#
# The releases are recomputed from the brew: the solids of each node are split into the
# parcel each lot has in it (a part of its additions, with the timing the transfers gave
# them), and each transformation is asked what each addition of a parcel gives to the liquid
# (`_gives`), with the same formulas that `brew` used, at the gravity its own contents
# reached. A transformation that dissolves an addition consumes it; the others carry on
# downstream, where a later transformation may dissolve them.

"""
    Contribution

What one lot of a quiver gives to a product (see [`contributions`](@ref)): the `lot`, the
`extract` it gives to the product's liquid (before fermentation: the extract behind the
original gravity), the `color` units it gives (lb × °L, as [`Liquid`](@ref) holds them), the
`isoalpha` acids it gives, and the share of each of the three in the product's totals, from
0 to 1 (`extract_share`, `color_share`, `isoalpha_share`).
"""
struct Contribution
    lot::Symbol
    extract::KgQ
    color::Float64
    isoalpha::MgQ
    extract_share::Float64
    color_share::Float64
    isoalpha_share::Float64
end

# the three measures a lot contributes, as they are released, carried and summed
const _Parts = @NamedTuple{extract::KgQ, color::Float64, isoalpha::MgQ}
_no_parts() = (extract = 0.0u"kg", color = 0.0, isoalpha = 0.0u"mg")
_parts_sum(a::_Parts, b::_Parts) = (extract = a.extract + b.extract, color = a.color + b.color,
                                    isoalpha = a.isoalpha + b.isoalpha)
_parts_times(f::Float64, a::_Parts) = (extract = f * a.extract, color = f * a.color,
                                       isoalpha = f * a.isoalpha)

# what a liquid holds of the three: the extract behind its original gravity, its colour units
# and its iso-alpha acids
_parts_of(l::Liquid) = (extract = uconvert(u"kg", _extract_equivalent(l)), color = l.color,
                        isoalpha = l.isoalpha)

_share(x::Float64, total::Float64) = iszero(total) ? 0.0 : x / total
_share(x::KgQ, total::KgQ) = iszero(total) ? 0.0 : float(uconvert(NoUnits, x / total))
_share(x::MgQ, total::MgQ) = iszero(total) ? 0.0 : float(uconvert(NoUnits, x / total))

# the fraction of the liquid of the contents `c` that an arrow moved (`moved`): a transfer
# and a drain move a uniform part of it (a transformation all of it, counted apart)
function _liquid_fraction(moved::Contents, c::Contents)
    m = total_mass(c.liquid)
    return m > 0u"kg" ? float(uconvert(NoUnits, total_mass(moved.liquid) / m)) : 0.0
end

_solids_mass(c::Contents) = sum(s -> _on_solid(solid_mass, s), c.solids; init = 0.0u"kg")

# the ingredients of `c` given as counts (packs of yeast), which weigh nothing
function _solids_count(c::Contents)
    n = 0.0
    for s in c.solids
        s isa Addition{Fermentable, Float64} && (n += s.amount)
        s isa Addition{Hop, Float64} && (n += s.amount)
        s isa Addition{Culture, Float64} && (n += s.amount)
    end
    return n
end

# the fraction of the solids of `c` that an arrow moved: of their mass, or else of their
# counts (a drain moves none of them)
function _solid_fraction(moved::Contents, c::Contents)
    m = _solids_mass(c)
    m > 0u"kg" && return float(uconvert(NoUnits, _solids_mass(moved) / m))
    n = _solids_count(c)
    return n > 0 ? _solids_count(moved) / n : 0.0
end

# the fraction of the liquid of each node of `q` that reaches the liquid of the `product`,
# following the arrows: unlike `attribution`, what a node leaves behind reaches nothing
function _reach(res::BrewResult, q::Quiver, product::Symbol)
    f = Dict{Symbol, Float64}()
    for n in Iterators.reverse(res.order)
        if n === product
            f[n] = 1.0
            continue
        end
        s = 0.0
        c = res[n]
        for (d, i, a) in _outgoing(q, n)
            moved = res[n => d][i].moved
            # (a transformation turns all the liquid into the next stage)
            w = a isa AbstractTransformation ? 1.0 : _liquid_fraction(moved, c)
            s += w * get(f, d, 0.0)
        end
        f[n] = s
    end
    return f
end

# the additions of `c` alone, the solids that can still give something to a liquid: a parcel
# holds a lot's share of them, and what a transformation dissolves leaves it
function _additions(c::Contents)
    out = AbstractSolid[]
    for s in c.solids
        s isa Addition && push!(out, s)
    end
    return Contents(zero(Liquid), out)
end

# the extract and the colour units a fermentable gives when it dissolves, as parts
function _dissolved_parts(s::Addition{Fermentable, KgQ}, conversion)
    e, color = _dissolved(s, conversion)
    return (extract = uconvert(u"kg", e), color = color, isoalpha = 0.0u"mg")
end

#     _gives(t, s, gavg, models)
#
# What the addition `s` gives to the liquid in the transformation `t`, and whether it is
# still an addition afterwards, to be dissolved further on. `gavg` is the mean gravity of a
# boil, at which its hops isomerize (`_boil_gravity`).
_gives(::AbstractTransformation, ::AbstractSolid, gavg, models::Models) = (_no_parts(), true)

# a mash rest: the soluble fermentables dissolve completely, the others by its conversion
_gives(t::MashRest, s::Addition{Fermentable, KgQ}, gavg, models::Models) =
    (_dissolved_parts(s, soluble(s.ingredient) ? 1.0 : t.conversion), false)

# a boil: the soluble fermentables dissolve, the grain waits for a mash rest
_gives(::Boil, s::Addition{Fermentable, KgQ}, gavg, models::Models) =
    soluble(s.ingredient) ? (_dissolved_parts(s, 1.0), false) : (_no_parts(), true)

# and each hop isomerizes during its own time in the boil and in the stand
function _gives(t::Boil, s::Addition{Hop, KgQ}, gavg, models::Models)
    iso = _on_bitterness(models.bitterness) do bm
        _on_gravity(e -> _isomerized(s, t, bm, gavg, e), models.gravity)
    end
    return (extract = 0.0u"kg", color = 0.0, isoalpha = uconvert(u"mg", iso)), false
end

# a fermentation dissolves the soluble fermentables too; it turns extract into alcohol, which
# does not change the extract behind the original gravity, nor which lot it came from
_gives(::Ferment, s::Addition{Fermentable, KgQ}, gavg, models::Models) =
    soluble(s.ingredient) ? (_dissolved_parts(s, 1.0), false) : (_no_parts(), true)

# bottle conditioning ferments the priming sugar whole, into the alcohol the original gravity
# of the bottles counts (and no colour: `Prime` gives the liquid none)
function _gives(t::Prime, s::Addition{Fermentable, KgQ}, gavg, models::Models)
    soluble(s.ingredient) || return (_no_parts(), true)
    _, alcohol = _priming_yield(t.sugar, s.amount)
    return (extract = uconvert(u"kg", EXTRACT_PER_ETHANOL * alcohol), color = 0.0,
            isoalpha = 0.0u"mg"), false
end

# the gravity the hops of a boil isomerize at; no other transformation has one
_mean_gravity(b::Boil, c::Contents, models::Models) =
    _on_gravity(e -> _boil_gravity(b, c, e), models.gravity)
_mean_gravity(::AbstractTransformation, ::Contents, ::Models) = zero(SgQ)

_parcels() = Dict{Symbol, Contents}()

"""
    contributions(res::BrewResult, q::Quiver, product) -> Vector{Contribution}

What each lot of `q` (a node without predecessors) gives to the `product` (a node): its
extract, its colour units and its iso-alpha acids in the product's liquid, with the share of
each in the product's totals, as a [`Contribution`](@ref) per lot, in the order of the brew.

A contribution is not a share (see [`shares`](@ref)): a lot can be used whole and still give
only part of the extract, and two lots used alike can give very different colour. What a lot
releases into a liquid — the extract and the colour units a fermentable gives when it
dissolves, the iso-alpha acids a hop gives in a boil, what the liquid of the lot itself holds
— is followed from there to the product, with the fraction of the liquid that each arrow
moves; what a node leaves behind (spent grain, trub, yeast cake) reaches nothing.

The contributions are exact, and add up to what the brew computes for the product: the
extract to the extract behind its original gravity (counted before fermentation, which turns
extract into alcohol without changing which lot it came from), the colour units to the
`color` of its liquid, and the iso-alpha acids to its `isoalpha`, so that its bitterness in
IBU is the sum of the IBU each lot gives. A lot that gives nothing of a measure, such as a
hop of extract or a malt of iso-alpha acids, gives 0.

```julia
for x in contributions(res, q, :bottles)
    println(x.lot, ": ", round(100 * x.extract_share; digits = 1), "% of the extract, ",
            round(100 * x.color_share; digits = 1), "% of the colour")
end
```
"""
function contributions(res::BrewResult, q::Quiver, product::Symbol)
    haskey(q, product) || throw(ArgumentError("there is no node labelled :$product"))
    reach = _reach(res, q, product)
    given = Dict{Symbol, _Parts}()                  # lot => what it gives the product
    held = Dict{Symbol, Dict{Symbol, Contents}}()   # node => lot => its parcel of additions
    lots = Symbol[]
    for n in res.order
        at = get!(_parcels, held, n)
        if _issource(q, n)
            push!(lots, n)
            initial = q[n].initial
            # what the liquid of the lot itself holds (a wort, an extract bought as a lot)
            given[n] = _parts_times(reach[n], _parts_of(initial.liquid))
            own = _additions(initial)
            iszero(own) || (at[n] = own)
        end
        isempty(at) && continue
        c = res[n]
        ves = _equipment_of(q, n)
        for (d, i, arrow) in _outgoing(q, n)
            a = _resolve(arrow, ves)
            moved = res[n => d][i].moved
            to = get!(_parcels, held, d)
            if a isa AbstractTransformation
                _on_transformation(a) do t
                    gavg = _mean_gravity(t, c, res.models)
                    for (lot, parcel) in at
                        parts = _no_parts()
                        kept = AbstractSolid[]
                        for s in parcel.solids
                            p, keep = _on_solid(x -> _gives(t, x, gavg, res.models), s)
                            parts = _parts_sum(parts, p)
                            keep && push!(kept, s)
                        end
                        given[lot] = _parts_sum(get(given, lot, _no_parts()),
                                                _parts_times(reach[d], parts))
                        isempty(kept) && continue
                        to[lot] = get(to, lot, zero(Contents)) + Contents(zero(Liquid), kept)
                    end
                end
            else
                f = _solid_fraction(moved, c)
                if f > 0
                    timing = a isa Transfer ? a.timing : nothing
                    for (lot, parcel) in at
                        to[lot] = get(to, lot, zero(Contents)) +
                                  _with_timing(f * parcel, timing)
                    end
                end
            end
        end
    end
    total = _parts_of(liquid(res[product]))
    out = Contribution[]
    for lot in lots
        p = get(given, lot, _no_parts())
        push!(out, Contribution(lot, p.extract, p.color, p.isoalpha,
                                _share(p.extract, total.extract), _share(p.color, total.color),
                                _share(p.isoalpha, total.isoalpha)))
    end
    return out
end
