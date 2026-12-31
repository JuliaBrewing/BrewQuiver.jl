# Arrows: the processes of the quiver, from the contents of a node to another.
#
# - a `Transfer` moves a uniform part of the contents (or the rest);
# - a `Drain` moves the liquid only, leaving behind the solids and what they retain;
# - a transformation (`MashRest`, `Boil`, `Chill`, `Ferment`, `Prime`, `Carbonate`) turns all the
#   contents of a node into the next state of the same vessel. A new transformation `T`
#   implements `transform(t::T, contents, models) -> (contents, released)`.
#
# Transfers and drains conserve the heat; the heat a transformation exchanges with the
# environment (to set a temperature, or with what it releases) is the difference of the heat
# of the contents before and after it, recorded by `brew` with what it released.

"""
    AbstractArrow

Supertype of the arrows of a [`Quiver`](@ref): [`Transfer`](@ref), [`Drain`](@ref) and the
transformations ([`AbstractTransformation`](@ref)).

A new subtype in BrewQuiver itself must also be added to the closed sets of types that keep
the WebAssembly build working: see "WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md).
"""
abstract type AbstractArrow end

"""
    AbstractTransformation <: AbstractArrow

Supertype of the arrows that turn all the contents of a node into the next state of the
same vessel: [`MashRest`](@ref), [`Boil`](@ref), [`Chill`](@ref), [`Ferment`](@ref),
[`Prime`](@ref), [`Carbonate`](@ref). A transformation must be the only arrow leaving its node. A new one
implements [`transform`](@ref) (see the guide "Extending BrewQuiver"). Transformations
defined outside BrewQuiver work natively, not in the WebAssembly build.

A new subtype in BrewQuiver itself must also be added to the closed sets of types that keep
the WebAssembly build working: see "WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md).
"""
abstract type AbstractTransformation <: AbstractArrow end

"""
    transform(t::AbstractTransformation, contents::Contents, models) -> (contents, released)

The contents after the transformation `t`, and what it released from the quiver, as a
NamedTuple `(water, co2)` of masses (negative for what it took in). The heat it gave off is
computed by [`brew`](@ref) from the heat of the contents before and after it (see
[`released`](@ref)): a transformation sets the temperature it imposes with
[`with_temperature`](@ref).
"""
function transform end

_minutes(t) = uconvert(u"minute", float(t))

"""
    duration(arrow::AbstractArrow)

How long the `arrow` takes: the `duration` of a transfer or a drain, the `time` of a
transformation. A new arrow type with a duration implements this method; the default is
no time. See [`timeline`](@ref).
"""
duration(::AbstractArrow) = 0.0u"minute"
duration(t::AbstractTransformation) = hasfield(typeof(t), :time) ? _minutes(t.time) : 0.0u"minute"

const Released = @NamedTuple{water::KgQ, co2::KgQ, heat::KJQ}
# what a transformation releases, (water, co2); and what an arrow released, with the heat
_released(water, co2) = (water = uconvert(u"kg", water)::KgQ, co2 = uconvert(u"kg", co2)::KgQ)
_released(water, co2, heat) = (water = uconvert(u"kg", water)::KgQ,
                               co2 = uconvert(u"kg", co2)::KgQ, heat = uconvert(u"kJ", heat)::KJQ)
released_nothing() = _released(0.0u"kg", 0.0u"kg", 0.0u"kJ")

"""
    Transfer(amount = nothing; remaining = nothing, at = nothing, duration = 0u"minute")

Moves a uniform part of the contents of a node: a volume (of the liquid), a mass, a fraction
(a percentage or a plain number from 0 to 1), or `nothing` for what is left by the other
arrows (shared equally among the transfers of the rest).

The ingredients moved arrive with the timing `remaining` or `at` (see [`Remaining`](@ref),
[`At`](@ref)), e.g. `Transfer(20u"g"; remaining = 10u"minute")` for a hop with 10 minutes
of boil left. The transfer takes the time `duration` (see [`timeline`](@ref)).
"""
struct Transfer <: AbstractArrow
    amount::Union{Nothing, Float64, LQ, KgQ}
    timing::Union{Nothing, AbstractTiming}
    duration::MinQ
end

_transfer_amount(::Nothing) = nothing
_transfer_amount(x::Real) = (0 ≤ x ≤ 1 ? float(x) :
                             throw(DomainError(x, "a fraction must be between 0 and 1")))
_transfer_amount(x::Unitful.DimensionlessQuantity) = _transfer_amount(float(uconvert(NoUnits, x)))
_transfer_amount(x::Unitful.Volume) = uconvert(u"L", float(x))
_transfer_amount(x::Unitful.Mass) = uconvert(u"kg", float(x))
_transfer_amount(x) = throw(ArgumentError("a transfer takes a volume, a mass, a fraction or " *
                                          "`nothing` (the rest), not $x"))

function Transfer(amount = nothing; remaining = nothing, at = nothing, duration = 0u"minute")
    remaining === nothing || at === nothing ||
        throw(ArgumentError("give either `remaining` or `at`, not both"))
    timing = remaining !== nothing ? Remaining(remaining) : at !== nothing ? At(at) : nothing
    return Transfer(_transfer_amount(amount), timing, _minutes(duration))
end

# the fraction of the contents `c` taken by the transfer
_fraction_of(::Nothing, c, eq) = nothing
_fraction_of(f::Float64, c, eq) = f
function _fraction_of(v::LQ, c, eq)
    total = volume(c; eq)
    return iszero(total) ? 0.0 : float(uconvert(NoUnits, v / total))
end
function _fraction_of(m::KgQ, c, eq)
    total = total_mass(c)
    return iszero(total) ? 0.0 : float(uconvert(NoUnits, m / total))
end

"""
    Drain(; absorption = nothing, retain = nothing, duration = nothing, hop_absorption = nothing)

Moves the liquid of a node, leaving behind its solids, the liquid absorbed by the grain
(`absorption` per mass of grain, see [`grist`](@ref)), the liquid absorbed by the hops
(`hop_absorption` per mass of hops, fresh or spent, e.g. after a dry hop) and the volume
`retain` (dead space, trub, yeast cake). It acts on what the transfers of amounts leave, before the transfers of
the rest; a node has at most one drain. Draining takes the time `duration` (see
[`timeline`](@ref)).

What is not given comes from the [`Vessel`](@ref) of the node, if it is equipped (see
[`equip!`](@ref)): its grain absorption, its dead space, and its drain rate for the
duration; or else 1.0 L/kg of grain absorption, no hop absorption, nothing retained and no
time.
"""
struct Drain <: AbstractArrow
    absorption::Union{Nothing, typeof(1.0u"L/kg")}
    retain::Union{Nothing, LQ}
    duration::Union{Nothing, MinQ}
    hop_absorption::Union{Nothing, typeof(1.0u"L/kg")}
end
_maybe(f, ::Nothing) = nothing
_maybe(f, x) = f(x)
Drain(; absorption = nothing, retain = nothing, duration = nothing, hop_absorption = nothing) =
    Drain(_maybe(x -> uconvert(u"L/kg", float(x)), absorption),
          _maybe(x -> uconvert(u"L", float(x)), retain), _maybe(_minutes, duration),
          _maybe(x -> uconvert(u"L/kg", float(x)), hop_absorption))

# the mass of hops in `c`, fresh or spent
_hops(c::Contents) = sum((s isa Addition{Hop, KgQ} ? s.amount : s isa HopMatter ? s.mass : 0.0u"kg"
                          for s in c.solids); init = 0.0u"kg")

const DEFAULT_ABSORPTION = 1.0u"L/kg"
const DEFAULT_EVAPORATION = 4.0u"L/hr"

duration(a::Transfer) = a.duration
duration(a::Drain) = something(a.duration, 0.0u"minute")

# split `c` into the liquid drained and what stays
# a volume in a message, as `round(u"L", v; digits = 2)` shows it (without Unitful's show,
# which the WebAssembly build can't compile)
_litres(v) = string(round(ustrip(u"L", v); digits = 2), " L")

function _drain(d::Drain, c::Contents, eq)
    v = volume(c; eq)
    kept = grist(c) * something(d.absorption, DEFAULT_ABSORPTION) + something(d.retain, 0.0u"L") +
           _hops(c) * something(d.hop_absorption, 0.0u"L/kg")
    # (all of it retained, up to rounding errors: nothing is drained)
    kept > v && isapprox(kept, v; rtol = 1e-9) && (kept = v)
    kept ≤ v || throw(ArgumentError(
        "not enough liquid to drain: $(_litres(v)) available, " *
        "$(_litres(kept)) retained by the grain and the vessel"))
    f = iszero(v) ? 0.0 : 1 - float(uconvert(NoUnits, kept / v))
    return Contents(f * c.liquid), Contents((1 - f) * c.liquid, c.solids, c.solids_heat)
end

# Dissolution of fermentables: their moisture joins the water, the fraction `conversion`
# of their potential extract dissolves, with their color (lb × °L), and the rest is residue.

# the extract and the color units (lb × °L) a fermentable gives to the liquid when the
# fraction `conversion` of its potential extract dissolves
function _dissolved(p::Addition{Fermentable, KgQ}, conversion)
    f, m = p.ingredient, p.amount
    return conversion * potential_extract(m, f.yield; moisture = f.moisture),
           ustrip(u"lb", m) * ustrip(u"°L", f.color)
end

function _dissolve(p::Addition{Fermentable, KgQ}, conversion)
    f, m = p.ingredient, p.amount
    e, color = _dissolved(p, conversion)
    w = m * f.moisture
    l = Liquid(; water = w, extract = e, color = color)
    return l, Residue(m - w - e, grist(p))
end

# dissolve the solids for which `which(addition)` holds; returns the new contents, with the
# same heat (the heat of solution is neglected)
function _dissolve(c::Contents, conversion, which)
    l = c.liquid
    rest = AbstractSolid[]
    for s in c.solids
        if s isa Addition{Fermentable, KgQ} && which(s.ingredient)
            dl, r = _dissolve(s, conversion)
            l += dl
            push!(rest, r)
        else
            push!(rest, s)
        end
    end
    return Contents(l, rest, heat(c) - heat(l))
end
_dissolve_soluble(c::Contents) = _dissolve(c, 1.0, soluble)

_temperature(t) = uconvert(u"°C", float(t))

"""
    MashRest(; temperature = 67u"°C", time = 60u"minute", conversion = 95u"percent")

A mash rest: the grain in the node gives the fraction `conversion` of its potential extract
(and its moisture and color) to the liquid, at `temperature`, leaving its [`Residue`](@ref),
the spent grain. Soluble fermentables dissolve completely. The mash is brought to
`temperature`, with the heat it takes in or gives off; [`rest_temperatures`](@ref) gives the
temperature it reaches by the mixing alone.
"""
struct MashRest <: AbstractTransformation
    temperature::CQ
    time::MinQ
    conversion::Float64
end
MashRest(; temperature = 67u"°C", time = 60u"minute", conversion = 95u"percent") =
    MashRest(_temperature(temperature), _minutes(time), _fraction(conversion))

function transform(m::MashRest, c::Contents, models)
    c = _dissolve(_dissolve_soluble(c), m.conversion, f -> !soluble(f))
    return with_temperature(c, m.temperature), _released(0.0u"kg", 0.0u"kg")
end

"""
    Boil(; time = 60u"minute", evaporation = nothing, stand = 0u"minute",
           stand_temperature = 80u"°C")

Boils the contents of a node for `time`, evaporating water at the rate `evaporation` (a
volume, or a fraction of the volume, per time; if not given, the evaporation rate of the
[`Vessel`](@ref) of the node, or else 4 L/h) and driving off the CO₂, followed by a hop stand
(or whirlpool) of `stand` at `stand_temperature`. Soluble fermentables dissolve; each hop
isomerizes during its own time in the boil (see [`AbstractTiming`](@ref)) and in the stand,
with the utilization model `models.bitterness` at the mean of the gravities before and
after the boil and the factor [`HOP_FORM_FACTORS`](@ref) of its form, leaving its
[`HopMatter`](@ref). A time in the stand counts as `isomerization_factor(stand_temperature)`
times as much boil, by the isomerization rate of BrewingFormulas.

The timing of the hops counts from the boil: [`Remaining`](@ref) is the time left in the
boil, before the stand, and [`At`](@ref) a time from the start of the boil, so that a hop
added `At(time + 10u"minute")` stands for the last `stand - 10u"minute"`. The boil and the
stand take `time + stand` (see [`duration`](@ref)), and the wort is left at
`stand_temperature` after a stand.
"""
struct Boil <: AbstractTransformation
    time::MinQ
    evaporation::Union{Nothing, typeof(1.0u"L/hr"), typeof(1.0u"hr^-1")}
    stand::MinQ
    stand_temperature::CQ
end

_rate(r::Unitful.VolumeFlow) = uconvert(u"L/hr", float(r))
_rate(r::Unitful.Frequency) = uconvert(u"hr^-1", float(r))

Boil(; time = 60u"minute", evaporation = nothing, stand = 0u"minute",
     stand_temperature = 80u"°C") =
    Boil(_minutes(time), _maybe(_rate, evaporation), _minutes(stand), _temperature(stand_temperature))

duration(b::Boil) = b.time + b.stand

# the times of a hop in the boil and in the stand that follows
# (for a timing of an abstract type)
@inline _boil_times(timing, b::Boil) = _on_timing(x -> _boil_times_of(x, b), timing)
function _boil_times_of(timing, b::Boil)
    boil = duration_in(timing, b.time)
    late = timing isa At ? max(zero(b.stand), timing.time - b.time) : zero(b.stand)
    return boil, max(zero(b.stand), b.stand - late)
end

transform(b::Boil, c::Contents, models) =
    _on_gravity(e -> _on_bitterness(bm -> _boil(b, c, bm, e), models.bitterness), models.gravity)

# The boil, with the equivalence between sugar content and specific gravity resolved: `eq` is
# one model here, and so are the quantities it is passed in.

# the liquid after the water the boil `b` evaporates from it (never more than the water
# there is) and the CO₂ it drives off, with that mass of water
function _evaporated(b::Boil, l::Liquid, eq)
    rate = something(b.evaporation, DEFAULT_EVAPORATION)
    w = min(_kg(evaporated_volume(volume(l; eq), rate, b.time)), l.water)
    boiled = Liquid(l.water - w, l.extract, l.alcohol, l.isoalpha, l.color, 0.0u"g", 0.0u"kJ",
                    l.minerals)
    return boiled, w
end

# the mean of the gravities before and after the boil `b` of the contents `c`, the gravity
# its hops isomerize at
function _boil_gravity(b::Boil, c::Contents, eq)
    before = _dissolve_soluble(c).liquid
    after, _ = _evaporated(b, before, eq)
    return (gravity(before; eq) + gravity(after; eq)) / 2
end

# the iso-alpha acids the hop addition `s` gives in the boil `b`, at its mean gravity `gavg`:
# its own time in the boil and in the stand, with the factor of its form
function _isomerized(s::Addition{Hop, KgQ}, b::Boil, bitterness::BitternessModel, gavg, eq)
    h = s.ingredient
    boil, stand = _boil_times(s.timing, b)
    f = iszero(b.stand) ? 0.0 : isomerization_factor(b.stand_temperature)
    return isomerized_alpha_acids(bitterness, s.amount, h.alpha, gavg, boil + f * stand;
                                  factor = hop_form_factor(h), eq)
end

function _boil(b::Boil, c::Contents, bitterness::BitternessModel, eq)
    c = _dissolve_soluble(c)
    before = c.liquid
    after, evaporated = _evaporated(b, before, eq)
    gavg = (gravity(before; eq) + gravity(after; eq)) / 2
    isoalpha = 0.0u"mg"
    rest = AbstractSolid[]
    for s in c.solids
        if s isa Addition{Hop, KgQ}
            iso = _isomerized(s, b, bitterness, gavg, eq)
            isoalpha += iso
            push!(rest, HopMatter(s.amount - uconvert(u"kg", iso)))
        else
            push!(rest, s)
        end
    end
    boiled = with_temperature(after + Liquid(; isoalpha),
                              iszero(b.stand) ? 100.0u"°C" : b.stand_temperature)
    return Contents(boiled, rest), _released(evaporated, before.co2)
end

"""
    Chill(; temperature = 20u"°C", time = 0u"minute")

Brings the contents of a node to `temperature`, e.g. the wort after the boil, before it is
transferred to the fermentor, giving off the heat to the environment (see
[`released`](@ref)). Nothing else changes (the volumes of the quiver are at 20 °C).
"""
struct Chill <: AbstractTransformation
    temperature::CQ
    time::MinQ
end
Chill(; temperature = 20u"°C", time = 0u"minute") = Chill(_temperature(temperature), _minutes(time))

transform(k::Chill, c::Contents, models) = with_temperature(c, k.temperature), _released(0.0u"kg", 0.0u"kg")

"""
    Ferment(; temperature = 20u"°C", time = 14u"d", attenuation = nothing)

Ferments the contents of a node with the cultures in it, down to the apparent `attenuation`
of its original extract: by default, the largest attenuation of the cultures present.
Soluble fermentables dissolve first.

By Balling, each 2.0665 g of extract give 1 g of ethanol, 0.9565 g of CO₂ and 0.11 g of
yeast, which joins the [`YeastCake`](@ref). The CO₂ escapes except for the residual CO₂ at
`temperature` (see `residual_co2`). The beer is left at `temperature`, exchanging with
the environment the heat this takes (the heat released by the fermentation itself is not
modelled).
"""
struct Ferment <: AbstractTransformation
    temperature::CQ
    time::typeof(1.0u"d")
    attenuation::Union{Nothing, Float64}
end
Ferment(; temperature = 20u"°C", time = 14u"d", attenuation = nothing) =
    Ferment(_temperature(temperature), uconvert(u"d", float(time)),
            attenuation === nothing ? nothing : _fraction(attenuation))

# References: J. De Clerck, A Textbook of Brewing, Chapman & Hall, 1958, after C. J. N.
# Balling; J. Šavel et al., "Interpolation formulas for Balling's alcohol factors", Kvasny
# prumysl 66 (2020) 239–244, doi:10.18832/kp2019.66.239.
transform(f::Ferment, c::Contents, models) =
    _on_gravity(e -> _ferment(f, c, e), models.gravity)

# the fermentation, with the equivalence resolved (see `_boil`)
function _ferment(f::Ferment, c::Contents, eq)
    c = _dissolve_soluble(c)
    cultures = Culture[]
    for s in c.solids
        s isa Addition{Culture} && push!(cultures, s.ingredient)
    end
    attenuation = if f.attenuation !== nothing
        f.attenuation
    elseif !isempty(cultures)
        maximum(x.attenuation for x in cultures)
    else
        throw(ArgumentError("there is no culture to ferment; transfer one or give the " *
                            "`attenuation`"))
    end
    l = c.liquid
    oe, _, _ = _extracts(l)
    ae = (1 - attenuation) * oe
    r = (0.1808oe + 0.8192ae) / 100              # target real extract, as a mass fraction
    e, m = ustrip(u"kg", l.extract), ustrip(u"kg", mass(l))
    Δe = max(0.0, (e - r * m) / (1 - r * 1.0665 / 2.0665)) * u"kg"
    produced = uconvert(u"g", 0.9565 / 2.0665 * Δe)
    grown = 0.11 / 2.0665 * Δe
    fermented = Liquid(l.water, l.extract - Δe, l.alcohol + Δe / 2.0665, l.isoalpha, l.color,
                       0.0u"g", 0.0u"kJ", l.minerals)
    residual = uconvert(u"g", _co2_density(residual_co2(f.temperature)) * volume(fermented; eq))
    co2 = min(residual, l.co2 + produced)
    fermented = with_temperature(Liquid(fermented.water, fermented.extract, fermented.alcohol,
                                        fermented.isoalpha, fermented.color, co2, 0.0u"kJ",
                                        fermented.minerals), f.temperature)
    rest = AbstractSolid[s isa Addition{Culture} ? YeastCake(_on_solid(solid_mass, s)) : s
                         for s in c.solids]
    push!(rest, YeastCake(grown))
    return Contents(fermented, rest), _released(0.0u"kg", l.co2 + produced - co2)
end

"""
    Prime(; sugar = CornSugar(), time = 14u"d")

Bottle or keg conditioning: the soluble fermentables in the node (the priming sugar) are
fully fermented, and their CO₂ stays dissolved. The CO₂ yield is that of `sugar`, an
`AbstractPrimingSugar` of BrewingFormulas; equal numbers of moles of ethanol and CO₂ are
produced, and the water balances the masses (the water of a monohydrate is released, the
water of the hydrolysis of sucrose is taken). See [`priming_mass`](@ref) for the mass of
sugar giving a carbonation level. The conditioning takes the given `time`.
"""
struct Prime{S <: AbstractPrimingSugar} <: AbstractTransformation
    sugar::S
    time::typeof(1.0u"d")
end
Prime(; sugar::AbstractPrimingSugar = CornSugar(), time = 14u"d") =
    Prime(sugar, uconvert(u"d", float(time)))

# the CO₂ and the ethanol the mass `m` of the priming `sugar` gives
function _priming_yield(sugar::AbstractPrimingSugar, m::KgQ)
    co2 = uconvert(u"g", co2_yield(sugar) * m)
    return co2, uconvert(u"kg", ETHANOL_PER_CO2 * co2)
end

function _prime(l::Liquid, s::KgQ, sugar)
    co2, alcohol = _priming_yield(sugar, s)
    water = s - alcohol - uconvert(u"kg", co2)
    return Liquid(l.water + water, l.extract, l.alcohol + alcohol, l.isoalpha, l.color,
                  l.co2 + co2, l.heat, l.minerals)
end

function transform(p::Prime, c::Contents, models)
    sugars = [s for s in c.solids if s isa Addition{Fermentable, KgQ} && soluble(s.ingredient)]
    s = sum(solid_mass, sugars; init = 0.0u"kg")
    rest = AbstractSolid[x for x in c.solids if !any(y -> y === x, sugars)]
    l = _prime(c.liquid, s, p.sugar)
    return Contents(l, rest, heat(c) - heat(l)), _released(0.0u"kg", 0.0u"kg")
end

"""
    priming_mass(contents, carbonation; sugar = CornSugar(), eq = SugarGravityQuad())

The mass of priming `sugar` that [`Prime`](@ref) needs to bring `contents` to the
`carbonation` level, in volumes of CO₂ (`2.5u"volsCO2"`), accounting for the CO₂ already
dissolved and for the change of volume due to the ethanol and water produced.
"""
function priming_mass(c::Contents, carbonation; sugar::AbstractPrimingSugar = CornSugar(),
                      eq = DEFAULT_MODELS.gravity)
    target = _co2_density(carbonation)
    l, s = c.liquid, 0.0u"kg"
    for _ in 1:50
        needed = uconvert(u"g", target * volume(_prime(l, s, sugar); eq)) - l.co2
        new = max(0.0u"kg", uconvert(u"kg", needed / co2_yield(sugar)))
        converged = abs(new - s) ≤ 1e-12u"kg"
        s = new
        converged && break
    end
    return uconvert(u"g", s)
end

"""
    Carbonate(carbonation; time = 2u"d")

Forced carbonation of the contents of a node to the `carbonation` level, in volumes of CO₂
(`2.5u"volsCO2"`), with CO₂ from outside the quiver (released as a negative mass), taking
the given `time`.
"""
struct Carbonate <: AbstractTransformation
    carbonation::typeof(1.0u"volsCO2")
    time::typeof(1.0u"d")
end
Carbonate(level::Unitful.Quantity; time = 2u"d") =
    Carbonate(_carbonation_level(level), uconvert(u"d", float(time)))

function transform(k::Carbonate, c::Contents, models)
    l = c.liquid
    target = _on_gravity(e -> uconvert(u"g", _co2_density(k.carbonation) * volume(l; eq = e)),
                         models.gravity)
    added = max(0.0u"g", target - l.co2)
    carbonated = Liquid(l.water, l.extract, l.alcohol, l.isoalpha, l.color, l.co2 + added,
                        l.heat, l.minerals)
    return Contents(carbonated, c.solids, c.solids_heat), _released(0.0u"kg", -added)
end
