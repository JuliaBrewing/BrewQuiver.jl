# Liquid: the state of a liquid stream (water, wort, beer, ...) flowing through the quiver.
#
# A liquid stores *extensive* quantities only, which are conserved: mixing two liquids is
# adding them, and splitting a liquid is scaling it. The intensive quantities (volume,
# gravity, ABV, IBU, color, ...) are derived from them with BrewingFormulas.
#
# Masses are used instead of volumes, since masses are additive and volumes are not
# (dissolving extract or mixing alcohol changes the volume). The total volume, at 20 °C, is
# always available with `volume`, computed from the masses and the gravity.
#
# The heat is extensive too: the enthalpy relative to `REFERENCE_TEMPERATURE`, with the heat
# capacities of water, extract and ethanol of BrewingFormulas. The temperature is derived
# from it, so that mixing conserves energy.

const KgQ = typeof(1.0u"kg")
const GQ = typeof(1.0u"g")
const MgQ = typeof(1.0u"mg")
const LQ = typeof(1.0u"L")
const CQ = typeof(1.0u"°C")
const MinQ = typeof(1.0u"minute")
const KJQ = typeof(1.0u"kJ")
const HCQ = typeof(1.0u"kJ/K")
const SgQ = typeof(1.0u"sg")
const PctQ = typeof(1.0u"percent")
const MgLQ = typeof(1.0u"mg/L")
const LKgQ = typeof(1.0u"L/kg")

const ETHANOL_DENSITY_20C = 0.78924u"kg/L"   # CRC Handbook of Chemistry and Physics
const ETHANOL_PER_CO2 = 46.068 / 44.0095 # equimolar ethanol and CO₂ in alcoholic fermentation
const EXTRACT_PER_ETHANOL = 2.0665       # g of extract per g of ethanol, by Balling (`_extracts`)

# A carbonation level, in volumes of CO₂ (`volsCO2`). A level in `vols`, volumes of
# dissolved gas of any kind, does not say which gas, and is rejected.
_carbonation_level(level::UnitfulBrewing.Carbonation) = uconvert(u"volsCO2", float(level))
_carbonation_level(::UnitfulBrewing.DissolvedGas) =
    _fail(() -> "a carbonation must be in volumes of CO₂, e.g. 2.5u\"volsCO2\"; `vols` counts " *
                "volumes of dissolved gas of any kind, so it does not say which gas")

# The same level as a mass concentration of CO₂, with UnitfulBrewing's `CarbonationDensity`
# (1 volsCO2 is 1.977 g/L, the density of CO₂ at 0 °C and 1 atm).
_co2_density(level) = uconvert(u"g/L", _carbonation_level(level), CarbonationDensity())

"""
    Minerals(; calcium = 0u"mg", magnesium = 0u"mg", sodium = 0u"mg", chloride = 0u"mg",
               sulfate = 0u"mg", alkalinity = 0u"mg", other = 0u"mg")

The minerals dissolved in a liquid, as conserved quantities: the masses of calcium,
magnesium, sodium, chloride and sulfate, the alkalinity as a mass of CaCO₃ (the equivalents
of bicarbonate, carbonate and hydroxide, less those of the acids added; it can be negative),
and the mass of the other species dissolved (bicarbonate, carbonate, hydroxide, acids, water
of crystallization), so that the mass of the salts and acids added is conserved. They are
mixed with `+` and split with `*` by a fraction, with the liquid. See [`WaterProfile`](@ref).
"""
struct Minerals
    calcium::MgQ
    magnesium::MgQ
    sodium::MgQ
    chloride::MgQ
    sulfate::MgQ
    alkalinity::MgQ
    other::MgQ
end
_mg(x) = uconvert(u"mg", float(x))
Minerals(; calcium = 0u"mg", magnesium = 0u"mg", sodium = 0u"mg", chloride = 0u"mg",
         sulfate = 0u"mg", alkalinity = 0u"mg", other = 0u"mg") =
    Minerals(_mg(calcium), _mg(magnesium), _mg(sodium), _mg(chloride), _mg(sulfate),
             _mg(alkalinity), _mg(other))
Base.zero(::Type{Minerals}) = Minerals()
Base.iszero(m::Minerals) = all(iszero(getfield(m, f)) for f in fieldnames(Minerals))
Base.:+(a::Minerals, b::Minerals) = Minerals((getfield(a, f) + getfield(b, f) for f in fieldnames(Minerals))...)
Base.:*(x::Real, m::Minerals) = Minerals((x * getfield(m, f) for f in fieldnames(Minerals))...)
Base.isapprox(a::Minerals, b::Minerals; rtol = 1e-8, atol = 1e-10) =
    all(isapprox(ustrip(u"mg", getfield(a, f)), ustrip(u"mg", getfield(b, f)); rtol, atol)
        for f in fieldnames(Minerals))

# the mass of the dissolved species (the alkalinity is counted in `other`)
mineral_mass(m::Minerals) = m.calcium + m.magnesium + m.sodium + m.chloride + m.sulfate + m.other

"""
    REFERENCE_TEMPERATURE

The temperature of zero heat, 20 °C: the heat of a liquid or of contents (see [`heat`](@ref))
is their enthalpy relative to their state at 20 °C, the temperature at which the volumes of
the quiver are taken. A liquid or a solid with no heat is at 20 °C.
"""
const REFERENCE_TEMPERATURE = 20.0u"°C"

# the heat of a heat capacity `c` at the temperature `t`, and the temperature of a heat `h`
_heat_at(c, t) = uconvert(u"kJ", c * (uconvert(u"°C", float(t)) - REFERENCE_TEMPERATURE))
_temperature_of(h, c) = iszero(c) ? REFERENCE_TEMPERATURE :
                        uconvert(u"°C", REFERENCE_TEMPERATURE + uconvert(u"K", h / c))

"""
    Liquid(; water = 0u"kg", extract = 0u"kg", alcohol = 0u"kg", isoalpha = 0u"mg",
             color = 0.0, co2 = 0u"g", temperature = 20u"°C", heat = nothing,
             minerals = Minerals())

The state of a liquid (water, wort, beer, ...), given by its conserved quantities:

- `water`: mass of water (a volume is taken at 20 °C);
- `extract`: mass of dissolved (real) extract;
- `alcohol`: mass of ethanol;
- `isoalpha`: mass of iso-alpha acids;
- `color`: color units, as `lb × °L` (malt color units times volume in gal);
- `co2`: mass of dissolved CO₂;
- `heat`: the enthalpy relative to [`REFERENCE_TEMPERATURE`](@ref), given directly or as the
  heat of the liquid at `temperature`;
- `minerals`: the [`Minerals`](@ref) dissolved.

The temperature is derived from the heat (see [`temperature`](@ref)), with the heat capacity
of the water, the extract and the ethanol ([`heat_capacity`](@ref)); the iso-alpha acids,
the CO₂ and the minerals, a few grams at most, are not counted in it.

Liquids are mixed with `+` and split with `*` by a fraction, which add and scale all these
quantities, the heat included: the temperature of a mix is the one that conserves energy.
Derived quantities: [`temperature`](@ref), [`volume`](@ref), [`gravity`](@ref), [`original_gravity`](@ref), `real_extract`,
`abw`, `abv`, `ibu`, `srm`, [`carbonation`](@ref). See also [`water`](@ref) and
[`wort`](@ref).
"""
struct Liquid
    water::KgQ
    extract::KgQ
    alcohol::KgQ
    isoalpha::MgQ
    color::Float64
    co2::GQ
    heat::KJQ
    minerals::Minerals
end

_kg(x::Unitful.Mass) = uconvert(u"kg", float(x))
_kg(x::Unitful.Volume) = uconvert(u"kg", float(x) * BrewingFormulas.WATER_DENSITY_20C)

function Liquid(; water = 0u"kg", extract = 0u"kg", alcohol = 0u"kg", isoalpha = 0u"mg",
                color::Real = 0.0, co2 = 0u"g", temperature = nothing, heat = nothing,
                minerals::Minerals = Minerals())
    temperature === nothing || heat === nothing ||
        throw(ArgumentError("give either the `temperature` or the `heat` of a liquid, not both"))
    l = Liquid(_kg(water), _kg(extract), _kg(alcohol), uconvert(u"mg", float(isoalpha)),
               float(color), uconvert(u"g", float(co2)), 0.0u"kJ", minerals)
    return heat !== nothing ? _with_heat(l, heat) :
           with_temperature(l, something(temperature, REFERENCE_TEMPERATURE))
end

_with_heat(l::Liquid, h) = Liquid(l.water, l.extract, l.alcohol, l.isoalpha, l.color, l.co2,
                                  uconvert(u"kJ", float(h)), l.minerals)

"""
    heat_capacity(liquid)
    heat_capacity(contents)

The heat capacity of a `liquid`, in kJ/K: its masses of water, extract and ethanol times
their specific heats, `WATER_SPECIFIC_HEAT`, `EXTRACT_SPECIFIC_HEAT` and
`ETHANOL_SPECIFIC_HEAT` of BrewingFormulas. Of `contents`, with their solids, each with the
specific heat of grain, `GRAIN_HEAT` times that of water (and none for the ingredients given
as counts).
"""
heat_capacity(l::Liquid) = uconvert(u"kJ/K", WATER_SPECIFIC_HEAT * l.water +
                                             EXTRACT_SPECIFIC_HEAT * l.extract +
                                             ETHANOL_SPECIFIC_HEAT * l.alcohol)

"""
    heat(liquid)
    heat(contents)

The heat of a `liquid` or of `contents`, in kJ: their enthalpy relative to
[`REFERENCE_TEMPERATURE`](@ref). It is conserved by mixing and splitting; the
transformations that set a temperature exchange heat with the environment (see
[`released`](@ref)).
"""
heat(l::Liquid) = l.heat

"""
    temperature(liquid)
    temperature(contents)

The temperature of a `liquid` or of `contents`, from their [`heat`](@ref) and
[`heat_capacity`](@ref): the temperature at which their heat would be reached from
[`REFERENCE_TEMPERATURE`](@ref). Without heat capacity (nothing but CO₂ or minerals), the
reference temperature.
"""
temperature(l::Liquid) = _temperature_of(l.heat, heat_capacity(l))

"""
    WaterProfile(; calcium = 0u"mg/L", magnesium = 0u"mg/L", sodium = 0u"mg/L",
                   chloride = 0u"mg/L", sulfate = 0u"mg/L", bicarbonate = 0u"mg/L")

The concentrations of the main ions of a water (in mg/L or ppm), e.g. a water report or a
classic brewing water. See [`water`](@ref) and [`profile`](@ref).
"""
struct WaterProfile
    calcium::typeof(1.0u"mg/L")
    magnesium::typeof(1.0u"mg/L")
    sodium::typeof(1.0u"mg/L")
    chloride::typeof(1.0u"mg/L")
    sulfate::typeof(1.0u"mg/L")
    bicarbonate::typeof(1.0u"mg/L")
end
_mgL(x::Unitful.Quantity) = dimension(x) == dimension(u"mg/L") ? uconvert(u"mg/L", float(x)) :
                            uconvert(u"mg/L", float(x), DensityConcentration())
_mgL(x::Real) = iszero(x) ? 0.0u"mg/L" :
    throw(ArgumentError("give the concentration $x with its unit, e.g. mg/L or ppm"))
WaterProfile(; calcium = 0u"mg/L", magnesium = 0u"mg/L", sodium = 0u"mg/L", chloride = 0u"mg/L",
             sulfate = 0u"mg/L", bicarbonate = 0u"mg/L") =
    WaterProfile(_mgL(calcium), _mgL(magnesium), _mgL(sodium), _mgL(chloride), _mgL(sulfate),
                 _mgL(bicarbonate))

# the mg of CaCO₃ per mEq, and the bicarbonate per alkalinity as CaCO₃ (both from
# BrewingFormulas, so that the conversions are exact inverses)
const _EQ_CACO3 = 1 / milliequivalents(1.0u"mg/L")
const _HCO3_PER_ALK = 1 / ustrip(u"mg/L", alkalinity(1.0u"mg/L"))

# the minerals of a `volume` of water of the profile `p`
function Minerals(p::WaterProfile, volume::Unitful.Volume)
    v = uconvert(u"L", float(volume))
    return Minerals(; calcium = p.calcium * v, magnesium = p.magnesium * v, sodium = p.sodium * v,
                    chloride = p.chloride * v, sulfate = p.sulfate * v,
                    alkalinity = alkalinity(p.bicarbonate) * v, other = p.bicarbonate * v)
end

"""
    water(volume; temperature = 20u"°C", profile = nothing)

A liquid of water with the given `volume` at 20 °C, pure or with the ions of a
[`WaterProfile`](@ref), at `temperature`.
"""
water(volume::Unitful.Volume; temperature = 20u"°C", profile::Union{Nothing, WaterProfile} = nothing) =
    Liquid(; water = volume, temperature,
           minerals = profile === nothing ? Minerals() : Minerals(profile, volume))

"""
    wort(volume, gravity; temperature = 20u"°C", eq = SugarGravityQuad())

A liquid of unfermented wort with the given `volume`, at 20 °C, and `gravity`, at
`temperature`.
"""
function wort(volume::Unitful.Volume, gravity; temperature = 20u"°C",
              eq = DEFAULT_MODELS.gravity)
    return _on_gravity(eq) do x
        e = extract_mass(volume, gravity; eq = x)
        total = volume * specific_gravity(gravity; eq = x) * BrewingFormulas.WATER_DENSITY_20C
        Liquid(; water = uconvert(u"kg", total) - e, extract = e, temperature)
    end
end

Base.zero(::Type{Liquid}) = Liquid()
Base.iszero(l::Liquid) = iszero(mass(l)) && iszero(l.isoalpha) && iszero(l.co2) && iszero(l.color) &&
                        iszero(l.minerals)

"""
    mass(liquid)

The total mass of the `liquid`: water, extract and alcohol.
"""
mass(l::Liquid) = l.water + l.extract + l.alcohol

Base.:+(a::Liquid, b::Liquid) =
    Liquid(a.water + b.water, a.extract + b.extract, a.alcohol + b.alcohol,
           a.isoalpha + b.isoalpha, a.color + b.color, a.co2 + b.co2, a.heat + b.heat,
           a.minerals + b.minerals)

function Base.:*(f::Real, l::Liquid)
    f ≥ 0 || throw(DomainError(f, "a liquid can only be scaled by a nonnegative fraction"))
    return Liquid(f * l.water, f * l.extract, f * l.alcohol, f * l.isoalpha, f * l.color,
                  f * l.co2, f * l.heat, f * l.minerals)
end
Base.:*(l::Liquid, f::Real) = f * l

"""
    with_temperature(liquid, temperature)

The `liquid` at another `temperature`: with the heat it has at that temperature.
"""
with_temperature(l::Liquid, t::Unitful.Temperature) = _with_heat(l, _heat_at(heat_capacity(l), t))

function Base.isapprox(a::Liquid, b::Liquid; rtol = 1e-8, atol = 1e-10)
    m(x, y, u) = isapprox(ustrip(u, x), ustrip(u, y); rtol, atol)
    return m(a.water, b.water, u"kg") && m(a.extract, b.extract, u"kg") &&
           m(a.alcohol, b.alcohol, u"kg") && m(a.isoalpha, b.isoalpha, u"mg") &&
           isapprox(a.color, b.color; rtol, atol) && m(a.co2, b.co2, u"g") &&
           m(temperature(a), temperature(b), u"°C") &&
           isapprox(a.minerals, b.minerals; rtol, atol)
end

# Balling: original, real and apparent extracts in °P, as plain numbers.
# With E and A the mass percentages of extract and alcohol,
# OE = 100 (E + 2.0665 A) / (100 + 1.0665 A), which in masses reads as below; it is
# equivalent to `abw` in BrewingFormulas, ABW = (OE - RE) / (2.0665 - 0.010665 OE), and the
# apparent extract follows from RE = 0.1808 OE + 0.8192 AE.
# References: J. De Clerck, A Textbook of Brewing, Chapman & Hall, 1958, after C. J. N.
# Balling; M. L. Hall, "Brew By the Numbers", Zymurgy, Summer 1995, pp. 54–61 (Eqs. 11, 16).
function _extracts(l::Liquid)
    m = ustrip(u"kg", mass(l))
    m == 0 && return (0.0, 0.0, 0.0)
    e, a = ustrip(u"kg", l.extract), ustrip(u"kg", l.alcohol)
    oe = 100 * (e + 2.0665a) / (m + 1.0665a)
    re = 100 * e / m
    ae = (re - 0.1808oe) / 0.8192
    return (oe, re, ae)
end

"""
    gravity(liquid; eq = SugarGravityQuad())

The (apparent) specific gravity of the `liquid`, in `sg`.
"""
gravity(l::Liquid; eq = DEFAULT_MODELS.gravity) =
    _on_gravity(x -> specific_gravity(_extracts(l)[3] * u"°P"; eq = x), eq)

"""
    original_gravity(liquid; eq = SugarGravityQuad())

The original gravity of the `liquid`, in `sg`: the gravity it had before any fermentation,
by Balling's relations. For a blend, the original gravity of the blend.
"""
original_gravity(l::Liquid; eq = DEFAULT_MODELS.gravity) =
    _on_gravity(x -> specific_gravity(_extracts(l)[1] * u"°P"; eq = x), eq)

# The extract behind the original gravity of a liquid: the extract it holds plus the extract
# its ethanol was made from, the numerator of Balling's original extract above. Fermentation
# conserves it, so it is what the original gravity of a beer is made of.
_extract_equivalent(l::Liquid) = l.extract + EXTRACT_PER_ETHANOL * l.alcohol

BrewingFormulas.real_extract(l::Liquid) = _extracts(l)[2] * u"°P"

BrewingFormulas.apparent_attenuation(l::Liquid) =
    apparent_attenuation(_extracts(l)[1] * u"°P", _extracts(l)[3] * u"°P")

"""
    volume(liquid; eq = SugarGravityQuad())

The total volume of the `liquid` at 20 °C: its mass divided by its density.
"""
function volume(l::Liquid; eq = DEFAULT_MODELS.gravity)
    m = mass(l)
    iszero(m) && return 0.0u"L"
    s = ustrip(u"sg", gravity(l; eq))
    return uconvert(u"L", m / (s * BrewingFormulas.WATER_DENSITY_20C))
end

BrewingFormulas.abw(l::Liquid) =
    iszero(mass(l)) ? 0.0u"percent" : uconvert(u"percent", l.alcohol / mass(l))

BrewingFormulas.abv(l::Liquid; eq = DEFAULT_MODELS.gravity) = abv(DEFAULT_MODELS.abv, l; eq)
function BrewingFormulas.abv(::Balling, l::Liquid; eq = DEFAULT_MODELS.gravity)
    v = volume(l; eq)
    iszero(v) && return 0.0u"percent"
    return uconvert(u"percent", l.alcohol / ETHANOL_DENSITY_20C / v)
end
BrewingFormulas.abv(m::ABVModel, l::Liquid; eq = DEFAULT_MODELS.gravity) =
    _on_gravity(x -> abv(m, original_gravity(l; eq = x), gravity(l; eq = x); eq = x), eq)

function BrewingFormulas.ibu(l::Liquid; eq = DEFAULT_MODELS.gravity)
    v = volume(l; eq)
    return iszero(v) ? 0.0u"IBU" : ibu(l.isoalpha, v)
end

BrewingFormulas.mcu(l::Liquid; eq = DEFAULT_MODELS.gravity) =
    (v = ustrip(u"gal", volume(l; eq)); v == 0 ? 0.0 : l.color / v)

BrewingFormulas.srm(l::Liquid; eq = DEFAULT_MODELS.gravity) = srm(DEFAULT_MODELS.color, l; eq)
BrewingFormulas.srm(m::ColorModel, l::Liquid; eq = DEFAULT_MODELS.gravity) = srm(m, mcu(l; eq))

"""
    carbonation(liquid; eq = SugarGravityQuad())

The dissolved CO₂ of the `liquid`, in `volsCO2`, the volumes of CO₂ brewers call "vols".
"""
function carbonation(l::Liquid; eq = DEFAULT_MODELS.gravity)
    v = volume(l; eq)
    return iszero(v) ? 0.0u"volsCO2" : uconvert(u"volsCO2", l.co2 / v, CarbonationDensity())
end
