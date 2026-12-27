# Contents: what is in a vessel at a stage of the brewing, the nodes of the quiver.
#
# The contents are a liquid (the dissolved, conserved quantities) plus solids: ingredients
# as they were added (`Addition`), and what remains of them after a transformation (spent
# grain, hop matter, yeast). Like liquids, contents are mixed with `+` and split with `*`.
# The solids have a heat capacity, and the heat of the contents is shared between the liquid
# and the solids so that they are at the same temperature.

"""
    AbstractTiming

When an ingredient arrives in a node, relative to the transformation that follows it:
[`Remaining`](@ref) or [`At`](@ref). Without a timing, it is there from the start.
"""
abstract type AbstractTiming end

"""
    Remaining(time)

Arrival with `time` remaining in the next transformation, e.g. a hop added with 10 minutes
of boil left, or a dry hop with 3 days of fermentation left.
"""
struct Remaining <: AbstractTiming
    time::MinQ
end
Remaining(t::Unitful.Time) = Remaining(uconvert(u"minute", float(t)))

"""
    At(time)

Arrival `time` after the start of the next transformation.
"""
struct At <: AbstractTiming
    time::MinQ
end
At(t::Unitful.Time) = At(uconvert(u"minute", float(t)))

"""
    duration_in(timing, total)

How long an ingredient arriving with `timing` takes part in a transformation lasting `total`.
"""
duration_in(::Nothing, total) = total
duration_in(t::Remaining, total) = clamp(t.time, zero(total), total)
duration_in(t::At, total) = clamp(total - t.time, zero(total), total)

"""
    AbstractSolid

Supertype of the solids in [`Contents`](@ref): [`Addition`](@ref), [`Residue`](@ref),
[`HopMatter`](@ref), [`YeastCake`](@ref).

A new subtype in BrewQuiver itself must also be added to the closed sets of types that keep
the WebAssembly build working: see "WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md).
"""
abstract type AbstractSolid end

"""
    Addition(ingredient, amount; timing = nothing)

An `amount` of an `ingredient` as it was added: a mass, or a count (e.g. packs of yeast),
with its [`AbstractTiming`](@ref).
"""
struct Addition{I <: AbstractIngredient, A <: Union{KgQ, Float64}} <: AbstractSolid
    ingredient::I
    amount::A
    timing::Union{Nothing, AbstractTiming}
end
_addition_amount(x::Unitful.Mass) = uconvert(u"kg", float(x))
_addition_amount(x::Real) = (x ≥ 0 ? float(x) : throw(DomainError(x, "a count must be nonnegative")))
_addition_amount(x) = throw(ArgumentError("the amount of an ingredient is a mass or a count, not $x"))
Addition(i::AbstractIngredient, amount; timing = nothing) = Addition(i, _addition_amount(amount), timing)

"""
    Residue(mass, grist)

The insoluble residue of fermentables after their extract was dissolved: spent grain, with
the mass `grist` of the grain it came from, which sets the liquid it absorbs.
"""
struct Residue <: AbstractSolid
    mass::KgQ
    grist::KgQ
end

"""
    HopMatter(mass)

What remains of hops after a boil.
"""
struct HopMatter <: AbstractSolid
    mass::KgQ
end

"""
    YeastCake(mass)

The yeast after a fermentation: what was pitched (when given as a mass) and what grew.
"""
struct YeastCake <: AbstractSolid
    mass::KgQ
end

solid_mass(p::Addition{<:AbstractIngredient, KgQ}) = p.amount
solid_mass(::Addition) = 0.0u"kg"                         # counts
solid_mass(s::Union{Residue, HopMatter, YeastCake}) = s.mass

# the specific heat of the solids: that of grain, relative to water (BrewingFormulas)
const SOLID_SPECIFIC_HEAT = GRAIN_HEAT * WATER_SPECIFIC_HEAT
heat_capacity(s::AbstractSolid) = uconvert(u"kJ/K", SOLID_SPECIFIC_HEAT * solid_mass(s))
_heat_capacity(solids) = sum(s -> _on_solid(heat_capacity, s), solids; init = 0.0u"kJ/K")

grist(::AbstractSolid) = 0.0u"kg"
grist(p::Addition{Fermentable, KgQ}) = soluble(p.ingredient) ? 0.0u"kg" : p.amount
grist(r::Residue) = r.grist

_scale(f, p::Addition) = Addition(p.ingredient, f * p.amount, p.timing)
_scale(f, r::Residue) = Residue(f * r.mass, f * r.grist)
_scale(f, s::S) where {S <: Union{HopMatter, YeastCake}} = S(f * s.mass)

_isnull(p::Addition) = iszero(p.amount)
_isnull(r::Residue) = iszero(r.mass) && iszero(r.grist)
_isnull(s::Union{HopMatter, YeastCake}) = iszero(s.mass)

# solids with the same key are merged
_key(p::Addition) = (typeof(p), p.ingredient, p.timing)
_key(s::AbstractSolid) = typeof(s)
_combine(a::Addition, b::Addition) = Addition(a.ingredient, a.amount + b.amount, a.timing)
_combine(a::Residue, b::Residue) = Residue(a.mass + b.mass, a.grist + b.grist)
_combine(a::S, b::S) where {S <: Union{HopMatter, YeastCake}} = S(a.mass + b.mass)
_amounts(p::Addition) = (ustrip(p.amount),)
_amounts(r::Residue) = (ustrip(u"kg", r.mass), ustrip(u"kg", r.grist))
_amounts(s::Union{HopMatter, YeastCake}) = (ustrip(u"kg", s.mass),)

# whether `a` and `b` have the same key (as `isequal(_key(a), _key(b))`)
function _same_key(a::AbstractSolid, b::AbstractSolid)
    typeof(a) === typeof(b) || return false
    a isa Addition && b isa Addition || return true
    return a.ingredient === b.ingredient && a.timing === b.timing
end

# `_combine(a, b)` for solids of the same type
_combine_same(a::AbstractSolid, b::AbstractSolid) = _on_solid(x -> _combine(x, b::typeof(x)), a)

function _merge(solids)
    out = AbstractSolid[]
    for s in solids
        _on_solid(_isnull, s) && continue
        j = findfirst(x -> _same_key(x, s), out)
        if j === nothing
            push!(out, s)
        else
            out[j] = _combine_same(out[j], s)
        end
    end
    return out
end

"""
    Contents(liquid = zero(Liquid), solids = [])
    Contents(liquid, solids, solids_heat)
    Contents(ingredient => amount)

What is in a vessel at a stage of the brewing: a [`Liquid`](@ref) and solids
([`AbstractSolid`](@ref)). Contents are the nodes of a [`Quiver`](@ref); they are mixed
with `+` and split with `*` by a fraction.

The solids are at the temperature of the liquid, or, given `solids_heat` (their heat, see
[`heat`](@ref)), the heat of the liquid and of the solids is shared so that they reach a
common temperature ([`temperature`](@ref)). Without a liquid, solids are at
[`REFERENCE_TEMPERATURE`](@ref), 20 °C; see [`with_temperature`](@ref) for another one.

The derived quantities of the liquid (`volume`, `gravity`, `abv`, `ibu`, `srm`, ...) are
also available for the contents. See also [`total_mass`](@ref) and [`grist`](@ref).

A lot of a brewing salt or of an acid is held dissolved, its ions in the
[`Minerals`](@ref) of the liquid and not among the solids, so its amount is a mass, or a
volume for an acid, and never a count.
"""
struct Contents
    liquid::Liquid
    solids::Vector{AbstractSolid}
    solids_heat::KJQ
    function Contents(l::Liquid, solids, solids_heat::Unitful.Energy)
        s = _merge(solids)
        hs = uconvert(u"kJ", float(solids_heat))
        cl, cs = heat_capacity(l), _heat_capacity(s)
        if !iszero(cl + cs)
            # a common temperature, the one of the total heat
            θ = (l.heat + hs) / (cl + cs)
            l, hs = _with_heat(l, cl * θ), uconvert(u"kJ", cs * θ)
        end
        return new(l, s, hs)
    end
end
function Contents(l::Liquid, solids)
    s = _merge(solids)
    return Contents(l, s, _heat_at(_heat_capacity(s), temperature(l)))
end
Contents(l::Liquid = zero(Liquid)) = Contents(l, AbstractSolid[])
Contents(p::Pair{<:AbstractIngredient}) = Contents(zero(Liquid), AbstractSolid[Addition(p.first, p.second)])

# salts and acids are held dissolved: their ions, the alkalinity they add or take, and the
# mass of everything else (other species, water of crystallization, the acid)
function Contents(p::Pair{<:Salt, <:Unitful.Mass})
    m = uconvert(u"mg", float(p.second))
    i = ions(p.first.salt, m, 1u"L")
    c(x) = x * 1u"L"
    known = c(i.calcium) + c(i.magnesium) + c(i.sodium) + c(i.chloride) + c(i.sulfate)
    return Contents(Liquid(; minerals = Minerals(; calcium = c(i.calcium), magnesium = c(i.magnesium),
        sodium = c(i.sodium), chloride = c(i.chloride), sulfate = c(i.sulfate),
        alkalinity = c(i.alkalinity), other = m - known)))
end
function Contents(p::Pair{<:Acid, <:Union{Unitful.Mass, Unitful.Volume}})
    a = p.first.acid
    m = p.second isa Unitful.Mass ? uconvert(u"mg", float(p.second)) : uconvert(u"mg", float(p.second) * a.density)
    meq = acid_milliequivalents(a, m / a.density)
    return Contents(Liquid(; water = (1 - a.strength) * m,
        minerals = Minerals(; alkalinity = -meq * _EQ_CACO3 * u"mg", other = a.strength * m)))
end
# an agent that dissolves takes no count: it would be a solid that weighs nothing, gives no
# ions and never dissolves
Contents(p::Pair{<:Salt}) = throw(ArgumentError("a lot of $(p.first.name) is a mass, " *
    "e.g. 4 g: it dissolves in the water, so a count is not an amount for it"))
Contents(p::Pair{<:Acid}) = throw(ArgumentError("a lot of $(p.first.name) is a mass or a " *
    "volume, e.g. 2 mL: it dissolves in the water, so a count is not an amount for it"))
Contents(c::Contents) = c

"""
    liquid(contents), solids(contents)

The liquid and the solids of `contents`.
"""
liquid(c::Contents) = c.liquid
solids(c::Contents) = c.solids

Base.zero(::Type{Contents}) = Contents()
Base.iszero(c::Contents) = iszero(c.liquid) && isempty(c.solids)
Base.:+(a::Contents, b::Contents) =
    Contents(a.liquid + b.liquid, vcat(a.solids, b.solids), a.solids_heat + b.solids_heat)
Base.:*(f::Real, c::Contents) =
    Contents(f * c.liquid, AbstractSolid[_scaled(f, s) for s in c.solids], f * c.solids_heat)
_scaled(f, s::AbstractSolid) = _on_solid(x -> _scale(f, x), s)
Base.:*(c::Contents, f::Real) = f * c

"""
    total_mass(contents)

The mass of everything in `contents`: the liquid (with its iso-alpha acids and CO₂) and the
solids, except those given as counts. It is conserved by the quiver, up to what the
transformations release (evaporated water, CO₂).
"""
total_mass(l::Liquid) = mass(l) + uconvert(u"kg", l.isoalpha) + uconvert(u"kg", l.co2) +
                       uconvert(u"kg", mineral_mass(l.minerals))
total_mass(c::Contents) =
    total_mass(c.liquid) + sum(s -> _on_solid(solid_mass, s), c.solids; init = 0.0u"kg")

"""
    grist(contents)

The mass of grain in `contents`, fresh or spent, which sets the liquid it absorbs.
"""
grist(c::Contents) = sum(s -> _on_solid(grist, s), c.solids; init = 0.0u"kg")

heat_capacity(c::Contents) = heat_capacity(c.liquid) + _heat_capacity(c.solids)
heat(c::Contents) = c.liquid.heat + c.solids_heat
temperature(c::Contents) = _temperature_of(heat(c), heat_capacity(c))

# the same contents with the timing of their portions set
with_timing(c::Contents, ::Nothing) = c
with_timing(c::Contents, t::AbstractTiming) =
    Contents(c.liquid, AbstractSolid[_on_solid(x -> _retimed(x, t), s) for s in c.solids],
             c.solids_heat)
_retimed(p::Addition, t) = Addition(p.ingredient, p.amount, t)
_retimed(s::AbstractSolid, t) = s
# (for a timing of an abstract type)
_with_timing(c::Contents, t) = _on_timing(x -> with_timing(c, x), t)

"""
    with_temperature(contents, temperature)

The `contents` at another `temperature`, the liquid and the solids.
"""
with_temperature(c::Contents, t::Unitful.Temperature) =
    Contents(with_temperature(c.liquid, t), c.solids, _heat_at(_heat_capacity(c.solids), t))

function Base.isapprox(a::Contents, b::Contents; rtol = 1e-8, atol = 1e-10)
    isapprox(a.liquid, b.liquid; rtol, atol) || return false
    isapprox(ustrip(u"°C", temperature(a)), ustrip(u"°C", temperature(b)); rtol, atol) || return false
    da = Dict(_key(s) => s for s in a.solids)
    db = Dict(_key(s) => s for s in b.solids)
    keys(da) == keys(db) || return false
    return all(all(isapprox.(_amounts(da[k]), _amounts(db[k]); rtol, atol)) for k in keys(da))
end

# the derived quantities of the liquid
for f in (:volume, :gravity, :original_gravity, :carbonation)
    @eval $f(c::Contents; kwargs...) = $f(c.liquid; kwargs...)
end
for f in (:abv, :abw, :ibu, :srm, :mcu, :real_extract, :apparent_attenuation)
    @eval BrewingFormulas.$f(c::Contents; kwargs...) = $f(c.liquid; kwargs...)
end
BrewingFormulas.abv(m::ABVModel, c::Contents; kwargs...) = abv(m, c.liquid; kwargs...)
BrewingFormulas.srm(m::ColorModel, c::Contents; kwargs...) = srm(m, c.liquid; kwargs...)
