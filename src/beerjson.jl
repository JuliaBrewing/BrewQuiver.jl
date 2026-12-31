# BeerJSON interoperability: the ingredients and recipes of BeerJSON (through BeerJSON.jl)
# as the working types and quivers of BrewQuiver.
#
# The path from the text of a document to a quiver compiles to WebAssembly, so that a web
# version can import a recipe in the browser: the code here follows the rules of "WebAssembly"
# in CONTRIBUTING.md (no call on a value of an abstract type outside the closed sets, no
# `Any`, no lookup by the type of a value at run time, no closure over a variable that is
# assigned afterwards, no regular expressions and no logging). Writing a document
# (`src/export.jl`) is not on that path.

const BJ = BeerJSON

# --- The quantities of BeerJSON ---
#
# A record of BeerJSON holds a value and the name of its unit. `BeerJSON.quantity` reads the
# name through a table keyed by the type of the unit enumeration, and gives the quantity in
# the unit of the document: a lookup by the type of a value at run time, and a type per unit,
# neither of which the WebAssembly build can take. The readers below are a branch per unit
# name instead, generated from the tables, each converting to the one unit of its kind, so
# that the quantity of a record has a single concrete type. The tests check the names and the
# units against `BeerJSON.unit_table`.

const _BJ_VOLUMES = ("ml" => u"mL", "l" => u"L", "tsp" => UnitfulBrewing.tsp,
    "tbsp" => UnitfulBrewing.tbsp, "floz" => UnitfulBrewing.floz, "cup" => UnitfulBrewing.cup,
    "pt" => UnitfulBrewing.pt, "qt" => UnitfulBrewing.qt, "gal" => UnitfulBrewing.gal,
    "bbl" => UnitfulBrewing.bbl, "ifloz" => UnitfulBrewing.ifloz, "ipt" => UnitfulBrewing.ipt,
    "iqt" => UnitfulBrewing.iqt, "igal" => UnitfulBrewing.igal, "ibbl" => UnitfulBrewing.ibbl)
const _BJ_MASSES = ("mg" => u"mg", "g" => u"g", "kg" => u"kg", "lb" => u"lb", "oz" => u"oz")
const _BJ_TIMES = ("sec" => u"s", "min" => u"minute", "hr" => u"hr", "day" => u"d", "week" => u"wk")
const _BJ_TEMPERATURES = ("C" => u"°C", "F" => u"°F")
const _BJ_GRAVITIES = ("sg" => UnitfulBrewing.sg, "plato" => UnitfulBrewing.°P,
                       "brix" => UnitfulBrewing.Brix)
const _BJ_COLORS = ("EBC" => UnitfulBrewing.EBC, "Lovi" => UnitfulBrewing.°L,
                    "SRM" => UnitfulBrewing.SRM)
const _BJ_CONCENTRATIONS = ("ppm" => u"ppm", "ppb" => u"ppb", "mg/l" => u"mg/L")
const _BJ_PERCENTS = ("%" => u"percent",)
const _BJ_RATIOS = ("qt/lb" => UnitfulBrewing.qt / u"lb", "gal/lb" => UnitfulBrewing.gal / u"lb",
    "gal/oz" => UnitfulBrewing.gal / u"oz", "l/g" => u"L/g", "l/kg" => u"L/kg",
    "floz/oz" => UnitfulBrewing.floz / u"oz", "m^3/kg" => u"m^3/kg", "ft^3/lb" => u"ft^3/lb")
# (counts in "each", "pkg", ... are plain numbers)
const _BJ_COUNTS = ("1", "unit", "each", "dimensionless", "pkg")

# the equivalence between sugar content and specific gravity that reads a gravity in degrees
# Plato or Brix as a specific gravity: the one the formulas use by default
const _BJ_EQUIVALENCE = BrewingFormulas.DEFAULT_EQUIVALENCE

_bj_unit(name, kind) = _fail(() -> "$(repr(name)) is not a BeerJSON unit of a $kind")

for (f, R, table, to, kind) in (
        (:_bj_volume, :(BJ.VolumeType), _BJ_VOLUMES, u"L", "volume"),
        (:_bj_mass, :(BJ.MassType), _BJ_MASSES, u"kg", "mass"),
        (:_bj_time, :(BJ.TimeType), _BJ_TIMES, u"minute", "time"),
        (:_bj_temperature, :(BJ.TemperatureType), _BJ_TEMPERATURES, u"°C", "temperature"),
        (:_bj_color, :(BJ.ColorType), _BJ_COLORS, u"SRM", "color"),
        (:_bj_percent, :(BJ.PercentType), _BJ_PERCENTS, u"percent", "percentage"),
        (:_bj_ratio, :(BJ.SpecificVolumeType), _BJ_RATIOS, u"L/kg", "specific volume"))
    @eval function $f(x::$R)::$(typeof(1.0 * to))
        @inline
        name = x.unit.value
        $([:(name == $n && return uconvert($to, Float64(x.value) * $u)) for (n, u) in table]...)
        return _bj_unit(name, $kind)
    end
    @eval $f(::Nothing) = nothing
end

# a gravity, in specific gravity (see `_BJ_EQUIVALENCE`)
@eval function _bj_gravity(x::BJ.GravityType)::SgQ
    @inline
    name = x.unit.value
    $([u === UnitfulBrewing.sg ? :(name == $n && return Float64(x.value) * $u) :
       :(name == $n && return uconvert(UnitfulBrewing.sg, Float64(x.value) * $u, _BJ_EQUIVALENCE))
       for (n, u) in _BJ_GRAVITIES]...)
    return _bj_unit(name, "gravity")
end
_bj_gravity(::Nothing) = nothing

# a concentration, in milligrams per litre (parts per million through the density of water)
@eval function _bj_concentration(x::BJ.ConcentrationType)::MgLQ
    @inline
    name = x.unit.value
    $([:(name == $n && return _mgL(Float64(x.value) * $u)) for (n, u) in _BJ_CONCENTRATIONS]...)
    return _bj_unit(name, "concentration")
end
_bj_concentration(::Nothing) = nothing

# a count, as a plain number
@eval function _bj_count(x::BJ.UnitType)::Float64
    @inline
    name = x.unit.value
    $([:(name == $n && return Float64(x.value)) for n in _BJ_COUNTS]...)
    return _bj_unit(name, "count")
end
_bj_count(::Nothing) = nothing

# The amount of an addition, which BeerJSON gives as a mass, a volume or a count: each as a
# method, so that the call is resolved when the code is compiled.
_bj_mass_or_nothing(x::BJ.MassType) = _bj_mass(x)
_bj_mass_or_nothing(::BJ.VolumeType) = nothing
_bj_mass_or_nothing(::BJ.UnitType) = nothing
_bj_volume_or_nothing(x::BJ.VolumeType) = _bj_volume(x)
_bj_volume_or_nothing(::BJ.MassType) = nothing
_bj_volume_or_nothing(::BJ.UnitType) = nothing

# an amount, whichever of the three a record holds (the stock of an inventory, ...)
_bj_amount(::Nothing) = nothing
_bj_amount(x::BJ.MassType) = _bj_mass(x)
_bj_amount(x::BJ.VolumeType) = _bj_volume(x)
_bj_amount(x::BJ.UnitType) = _bj_count(x)

# --- Ingredients ---

const FERMENTABLE_KINDS = Dict("grain" => :grain, "dry extract" => :dry_extract,
    "extract" => :extract, "sugar" => :sugar, "fruit" => :fruit, "juice" => :juice,
    "honey" => :honey, "other" => :other)

const HOP_FORMS = Dict("extract" => :extract, "leaf" => :leaf, "leaf (wet)" => :wet_leaf,
    "pellet" => :pellet, "powder" => :powder, "plug" => :plug)

# Some documents give potentials such as 1038 sg, meaning 1.038 sg
_potential(g) = _potential_fixed(_bj_gravity(g))
function _potential_fixed(p)
    if unit(p) == u"sg" && p > 2u"sg"
        fixed = (1 + (ustrip(p) - 1000) / 1000) * u"sg"
        _warn(() -> "reading the potential $p as $fixed")
        return fixed
    end
    return p
end

_moisture(x::BJ.FermentableType) = _bj_percent(x.moisture)
_moisture(::BJ.FermentableAdditionType) = nothing
_di_ph(x::BJ.FermentableType) = x.di_ph === nothing ? nothing : Float64(x.di_ph.value)
_di_ph(::BJ.FermentableAdditionType) = nothing

"""
    Fermentable(x::FermentableAdditionType; moisture = nothing)
    Fermentable(x::FermentableType; moisture = nothing)

The fermentable of a BeerJSON fermentable or fermentable addition. Its yield is the fine
grind yield, or else the one given by its potential, both read on a dry basis. Without a
`moisture` (in the record or as a keyword), grains are taken with 4% and the other
fermentables with none, so that their yield applies to their mass as is.
"""
function Fermentable(x::Union{BJ.FermentableAdditionType, BJ.FermentableType}; moisture = nothing,
                     di_ph = nothing)
    kind = FERMENTABLE_KINDS[x.type.value]
    y = x.yield
    fine, potential = y.fine_grind, y.potential
    yield, from_potential = if fine !== nothing
        _bj_percent(fine), nothing
    elseif potential !== nothing
        nothing, _potential(potential)
    else
        _fail(() -> "the fermentable $(repr(x.name)) has no fine grind yield nor potential")
    end
    m = something(moisture, _moisture(x), kind === :grain ? 4.0u"percent" : 0.0u"percent")
    return Fermentable(x.name; kind, yield, potential = from_potential,
                       color = _bj_color(x.color), moisture = m,
                       di_ph = something(di_ph, _di_ph(x), Some(nothing)))
end

"""
    Hop(x::HopAdditionType; form = nothing)
    Hop(x::VarietyInformation; form = nothing)

The hop of a BeerJSON hop or hop addition, as pellets when the record has no form.
"""
function Hop(x::Union{BJ.HopAdditionType, BJ.VarietyInformation}; form = nothing)
    f = x.form
    return Hop(x.name; alpha = _bj_percent(x.alpha_acid),
               form = something(form, f === nothing ? :pellet : HOP_FORMS[f.value]))
end

"""
    Culture(x::CultureAdditionType; attenuation = nothing)
    Culture(x::CultureInformation; attenuation = nothing)

The culture of a BeerJSON culture or culture addition, with its attenuation (the mean of its
attenuation range), or else the given `attenuation`.
"""
function Culture(x::Union{BJ.CultureAdditionType, BJ.CultureInformation}; attenuation = nothing)
    a = something(_attenuation(x), attenuation, Some(nothing))
    a === nothing && _fail(() -> "the culture $(repr(x.name)) has no attenuation; give it " *
                                 "with the keyword `attenuation`")
    return Culture(x.name; attenuation = a, kind = Symbol(x.type.value), form = Symbol(x.form.value))
end
_attenuation(x::BJ.CultureAdditionType) = _bj_percent(x.attenuation)
function _attenuation(x::BJ.CultureInformation)
    range = x.attenuation_range
    range === nothing && return nothing
    return (_bj_percent(range.minimum) + _bj_percent(range.maximum)) / 2
end

# who a recipe is by: its author, and its coauthor after it
function _authors(r::BJ.RecipeType)
    co = r.coauthor
    (co === nothing || isempty(co)) && return r.author
    isempty(r.author) && return co
    return r.author * ", " * co
end

# --- Building quivers from recipes ---

"""
    AbstractCalibration

How [`Quiver`](@ref) adjusts a recipe to its stated efficiency: [`NoCalibration`](@ref) or
[`BrewhouseEfficiency`](@ref).
"""
abstract type AbstractCalibration end

"""
    NoCalibration()

The efficiency of a quiver built from a recipe follows from its processes: the conversion
of the mash (the recipe's, or 95%), the grain absorption, the dead spaces and losses.
"""
struct NoCalibration <: AbstractCalibration end

"""
    BrewhouseEfficiency()

The conversion of the mash is adjusted so that the brewhouse efficiency of the quiver (the
extract reaching the fermentor over the potential extract of the fermentables of the mash
and the boil) is the recipe's.
"""
struct BrewhouseEfficiency <: AbstractCalibration end

"""
    Vessel(item::EquipmentItemType)

The vessel of a BeerJSON equipment item: its maximum volume as capacity, its loss as dead
space, its grain absorption rate, its boil rate per hour as evaporation, and its drain rate.
"""
function Vessel(it::BJ.EquipmentItemType)
    rate, drain = it.boil_rate_per_hour, it.drain_rate_per_minute
    return Vessel(name = String(strip(it.name)), capacity = _bj_volume(it.maximum_volume),
                  dead_space = _bj_volume(it.loss),
                  absorption = _bj_ratio(it.grain_absorption_rate),
                  evaporation = rate === nothing ? nothing : _bj_volume(rate) / u"hr",
                  drain_rate = drain === nothing ? nothing : _bj_volume(drain) / u"minute")
end

# the vessels of an equipment used by `Quiver`, by the names of its vessels
_equipment(::Nothing) = Dict{Symbol, Vessel}()
function _equipment(e::BJ.EquipmentType)
    vs = Dict{Symbol, Vessel}()
    for it in e.equipment_items
        form = it.form.value
        name = form == "Mash Tun" || form == "Lauter Tun" ? :mashtun :
               form == "Brew Kettle" ? :kettle : form == "Fermenter" ? :fermentor : nothing
        name === nothing || (vs[name] = Vessel(it))
    end
    return vs
end

# a label of a numbered stage, e.g. `:mash_2` or `:mash_2_in` (`Symbol(:mash_, k)` gathers
# its arguments into a tuple of `Any`)
_sym(prefix::String, k::Integer) = Symbol(prefix * string(k))
_sym(prefix::String, k::Integer, suffix::String) = Symbol(prefix * string(k) * suffix)

# a label for an ingredient lot, from its name: its ASCII letters and digits in lower case,
# with the runs of anything else as `_` (written byte by byte, as the WebAssembly build has
# no regular expressions)
function _label(name::AbstractString, taken::Set{Symbol})
    out = UInt8[]
    for c in codeunits(lowercase(String(name)))
        if (UInt8('a') ≤ c ≤ UInt8('z')) || _isdigit(c)
            push!(out, c)
        elseif !isempty(out) && out[end] != UInt8('_')
            push!(out, UInt8('_'))
        end
    end
    while !isempty(out) && out[end] == UInt8('_')
        pop!(out)
    end
    s = isempty(out) ? "lot" : _isdigit(out[1]) ? "lot_" * String(out) : String(out)
    l, k = Symbol(s), 1
    while l in taken
        k += 1
        l = Symbol(s * "_" * string(k))
    end
    push!(taken, l)
    return l
end

# The timing of an addition, by its stage, as defined by BeerJSON (format 3.0, where
# beerjson/beerjson#220 settled the reference of `time`): in the boil, `time` counts back
# from the end of the boil, and a `duration` without `time` is a steep after the boil (a hop
# stand, not modelled yet: no boiling); in the mash, the fermentation and the packaging,
# `time` counts forward from the start of the step, and a `duration` without `time` is taken
# as staying until the end of the step.
# a boil addition steeping for `time` after the boil, placed once the stand is known
struct _Steep
    time::MinQ
end

const _AddTiming = Union{Nothing, Remaining, At, _Steep}

# an addition of a recipe: the ingredient, its amount (a mass or a count), the stage it is
# added at and its timing there
struct _Add
    ingredient::AbstractIngredient
    amount::Union{KgQ, Float64}
    stage::Symbol
    timing::_AddTiming
end

function _timing(t::Union{Nothing, BJ.TimingType}, stage::Symbol)::_AddTiming
    t === nothing && return nothing
    time = _bj_time(t.time)
    duration = _bj_time(t.duration)
    if stage === :boil
        # (an addition at the end of the boil with a duration steeps in the stand)
        time !== nothing && !(iszero(time) && duration !== nothing) && return Remaining(time)
        duration !== nothing && return _Steep(duration)
    else
        time !== nothing && return At(time)
        duration !== nothing && return Remaining(duration)
    end
    return nothing
end

# the stage an addition is used at, by the `use` of its timing, or `nothing`
function _use_stage(t::Union{Nothing, BJ.TimingType})::Union{Nothing, Symbol}
    t === nothing && return nothing
    u = t.use
    u === nothing && return nothing
    s = u.value
    s == "add_to_mash" && return :mash
    s == "add_to_boil" && return :boil
    s == "add_to_fermentation" && return :fermentation
    s == "add_to_package" && return :package
    return _fail(() -> "the use $(repr(s)) of an addition is not known")
end

# The record of a [`Library`](@ref) that completes an addition, or `nothing` when the library
# has none of that name (or there is no library). A library holds each kind of ingredient in
# a container of its own, so each of these is a lookup of one concrete type, which the
# WebAssembly build compiles (see "WebAssembly" in CONTRIBUTING.md). (`lib` is a `Library`,
# whose type is defined after this file.)
_library_fermentable(::Nothing, name::AbstractString) = nothing
function _library_fermentable(lib, name::AbstractString)
    haskey(lib.fermentables, name) || return nothing
    return lib.fermentables[name]
end
_library_hop(::Nothing, name::AbstractString) = nothing
function _library_hop(lib, name::AbstractString)
    haskey(lib.hops, name) || return nothing
    return lib.hops[name]
end
_library_culture(::Nothing, name::AbstractString) = nothing
function _library_culture(lib, name::AbstractString)
    haskey(lib.cultures, name) || return nothing
    return lib.cultures[name]
end

# the amount of a culture: its mass, its count, or one unit when it is given by volume
_culture_amount(x::BJ.MassType) = _addition_amount(_bj_mass(x))
_culture_amount(x::BJ.UnitType) = _bj_count(x)
_culture_amount(::BJ.VolumeType) = 1.0

# the mass of a lot of a water agent: its mass, or the mass of the volume of an acid solution
_agent_mass(::Salt, x) = _bj_mass_or_nothing(x)
function _agent_mass(i::Acid, x)
    m = _bj_mass_or_nothing(x)
    m === nothing || return m
    v = _bj_volume_or_nothing(x)
    return v === nothing ? nothing : uconvert(u"kg", v * i.acid.density)
end

# the additions of a recipe, each as an `_Add`
# (`att` is the attenuation of the recipe's gravities, or `nothing`; `attenuation` the default)
function _additions(r::BJ.RecipeType, boil_time::MinQ, att::Union{Nothing, Float64},
                    attenuation::Float64, library)
    adds = _Add[]
    ing = r.ingredients
    for a in ing.fermentable_additions
        known = _library_fermentable(library, a.name)
        f = Fermentable(a; moisture = known === nothing ? nothing : known.moisture,
                        di_ph = known === nothing ? nothing : known.di_ph)
        m = _bj_mass_or_nothing(a.amount)
        m === nothing &&
            _fail(() -> "the fermentable $(repr(a.name)) is given by volume; give its mass")
        stage = something(_use_stage(a.timing), soluble(f) ? :boil : :mash)
        stage === :boil && !soluble(f) &&
            _warn(() -> "the grain $(repr(a.name)) is added to the boil, where it gives no extract")
        push!(adds, _Add(f, _addition_amount(m), stage, _timing(a.timing, stage)))
    end
    hops = ing.hop_additions
    if hops !== nothing
        for a in hops
            m = _bj_mass_or_nothing(a.amount)
            if m === nothing
                _warn(() -> "the hop $(repr(a.name)) is given by volume; it is left out")
                continue
            end
            # the form of the addition, or the one the library knows, or pellets
            known = a.form === nothing ? _library_hop(library, a.name) : nothing
            h, t = Hop(a; form = known === nothing ? nothing : known.form), a.timing
            stage = something(_use_stage(t), :boil)
            time = _bj_time(t.time)
            if stage === :mash                       # mash hops: taken as first wort hops
                push!(adds, _Add(h, _addition_amount(m), :boil, nothing))
            elseif stage === :boil && time !== nothing && time > boil_time
                # (as in documents converted from BeerXML before beerjson/beerjson#268)
                _warn(() -> "the hop $(repr(a.name)) is added $time before the end of a " *
                            "$boil_time boil: it is taken as a dry hop")
                push!(adds, _Add(h, _addition_amount(m), :fermentation, Remaining(time)))
            else
                push!(adds, _Add(h, _addition_amount(m), stage, _timing(t, stage)))
            end
        end
    end
    cultures = ing.culture_additions
    if cultures !== nothing
        for a in cultures
            known = _library_culture(library, a.name)
            c = Culture(a; attenuation = something(att, known === nothing ? nothing :
                                                        known.attenuation, attenuation))
            stage = something(_use_stage(a.timing), :fermentation)
            push!(adds, _Add(c, _culture_amount(a.amount), stage, _timing(a.timing, stage)))
        end
    end
    # the water agents: salts and acids
    others = 0
    miscs = ing.miscellaneous_additions
    if miscs !== nothing
        for a in miscs
            if a.type.value != "water agent"
                others += 1
                continue
            end
            t = a.timing
            base = something(_use_stage(t), :mash)
            step = t === nothing ? nothing : t.step
            stage = base === :mash && step !== nothing ? _sym("mash_step_", step) : base
            kept = _on_water_agent(a.name) do i
                m = _agent_mass(i, a.amount)
                m === nothing && return false
                push!(adds, _Add(i, m, stage, nothing))
                return true
            end
            if kept === nothing
                _warn(() -> "the water agent $(repr(a.name)) is not known: it is left out")
                others += 1
            elseif !kept
                _warn(() -> "the water agent $(repr(a.name)) is not given by mass: it is left out")
            end
        end
    end
    ignored = others
    ignored > 0 && _info(() -> "$(repr(r.name)): ignoring $ignored miscellaneous additions")
    return adds
end

# The mash: the rests, with the water added before them (or `nothing`), and for a decoction
# the volume of mash to decoct (or `nothing`, for the step temperature) and the time to boil
# it; and the sparges. The strike water without an infusion temperature is at the strike
# temperature of the first step, for the grain at `grain_temperature`.
struct _Rest
    kind::Symbol
    temperature::CQ
    time::MinQ
    water::Union{Nothing, LQ}
    water_temperature::CQ
    decoction::Union{Nothing, LQ}
    decoction_time::Union{Nothing, MinQ}
end

# a sparge: its volume, or `nothing` when the recipe leaves it to be solved for, and its
# temperature
struct _Sparge
    amount::Union{Nothing, LQ}
    temperature::CQ
end

# the strike temperature that brings the grain to the first rest (the first rest always gets
# its water, so the second method is not reached)
_strike(T::CQ, amount::LQ, grain::CQ, grist::KgQ) =
    _temperature(strike_temperature(T, grain, amount, grist))
_strike(T::CQ, ::Nothing, grain::CQ, grist::KgQ) = T

function _mash_steps(r::BJ.RecipeType, grist::KgQ, mash_ratio::LKgQ, decoction_time::MinQ,
                     grain_temperature::CQ)::Tuple{Vector{_Rest}, Vector{_Sparge}}
    rests, sparges = _Rest[], _Sparge[]
    ms = r.mash
    water = 0.0u"L"
    if ms !== nothing
        for s in ms.mash_steps
            kind = s.type.value
            T, t = _bj_temperature(s.step_temperature), _bj_time(s.step_time)
            v = _bj_volume(s.amount)
            given = v !== nothing && !iszero(v) ? v : nothing
            Tw = _bj_temperature(s.infuse_temperature)
            if kind == "infusion" || kind == "temperature"
                amount = if isempty(rests) && given === nothing
                    ratio = s.water_grain_ratio
                    uconvert(u"L", (ratio === nothing ? mash_ratio : _bj_ratio(ratio)) * grist)
                elseif kind == "infusion" && given === nothing
                    # the water at the infusion temperature that raises the mash to this step
                    uconvert(u"L", infusion_volume(rests[end].temperature, T, water, grist;
                                                   infusion_temperature = something(Tw, 100.0u"°C")))
                else
                    given
                end
                amount === nothing || (water += amount)
                push!(rests, _Rest(Symbol(kind), T, t, amount,
                                   Tw !== nothing ? Tw :
                                   isempty(rests) ? _strike(T, amount, grain_temperature, grist) :
                                   100.0u"°C", nothing, nothing))
            elseif kind == "decoction"
                isempty(rests) && _fail(() -> "a decoction needs a mash to decoct: it cannot " *
                                              "be the first step (in $(repr(r.name)))")
                ramp = s.ramp_time
                push!(rests, _Rest(:decoction, T, t, nothing, T, given,
                                   ramp === nothing ? decoction_time : _bj_time(ramp)))
            elseif kind == "sparge"
                push!(sparges, _Sparge(given, T))
            elseif kind == "drain mash tun"
                continue
            else
                _fail(() -> "mash steps of type $(repr(kind)) are not supported yet " *
                            "(in $(repr(r.name)))")
            end
        end
    end
    if isempty(rests)
        w = uconvert(u"L", mash_ratio * grist)
        push!(rests, _Rest(:infusion, 67.0u"°C", 60.0u"minute", w,
                           _strike(67.0u"°C", w, grain_temperature, grist), nothing, nothing))
    end
    return rests, sparges
end

# the temperature of the grain of the mash, 20 °C if not given or if not below the first step
# (a grain at 0 °C is taken as not given, as in documents that write a 0 for a missing value)
function _grain_temperature(r::BJ.RecipeType)::CQ
    m = r.mash
    m === nothing && return 20.0u"°C"
    g = m.grain_temperature
    g === nothing && return 20.0u"°C"
    T = _bj_temperature(g)
    first = 67.0u"°C"
    for s in m.mash_steps
        kind = s.type.value
        if kind == "infusion" || kind == "temperature"
            first = _bj_temperature(s.step_temperature)
            break
        end
    end
    if !(0u"°C" < T < first)
        _warn(() -> "the grain temperature $T of $(repr(r.name)) is taken as 20 °C")
        return 20.0u"°C"
    end
    return T
end

# the fermentation: the temperature of its first step and the total time
function _fermentation(r::BJ.RecipeType)::Tuple{CQ, typeof(1.0u"d")}
    f = r.fermentation
    f === nothing && return (20.0u"°C", 14.0u"d")
    steps = f.fermentation_steps
    isempty(steps) && return (20.0u"°C", 14.0u"d")
    T = something(_bj_temperature(steps[1].start_temperature), 20.0u"°C")
    t = 0.0u"d"
    for s in steps
        st = s.step_time
        st === nothing || (t += uconvert(u"d", _bj_time(st)))
    end
    return (T, iszero(t) ? 14.0u"d" : t)
end

# the evaporation of a boiling decoction, relative to its volume
const DECOCTION_EVAPORATION = 10.0u"percent/hr"

# the fraction of a mash at `T1` to decoct (taken to boiling, 100 °C) to bring the mash to
# `T2` when returned, by the mixing of the quiver (by mass, as water)
_decoction_fraction(T1, T2) =
    clamp(float(uconvert(NoUnits, (_temperature(T2) - _temperature(T1)) /
                                  (100.0u"°C" - _temperature(T1)))), 0.0, 1.0)

# whether a boil step is at boiling
_hot(::Nothing) = false
_hot(x::BJ.TemperatureType) = _bj_temperature(x) ≥ 99u"°C"

# the step of the boil: the first one at 99 °C or more that does not end cooler, or 0
function _boil_step(steps)
    for k in eachindex(steps)
        s = steps[k]
        _hot(s.start_temperature) || continue
        e = s.end_temperature
        (e === nothing || _hot(e)) && return k
    end
    return 0
end

# The stand and the chilling after the boil, from the boil steps: after the step of the
# boil (the first one at 99 °C or more), the steps ending at 60 °C or more are a stand, at
# the temperature they end at, and the others chill the wort. Returns (stand, stand
# temperature or `nothing`, chilling time).
function _boil_steps(r::BJ.RecipeType)::Tuple{MinQ, Union{Nothing, CQ}, MinQ}
    stand, T, chill = 0.0u"minute", nothing, 0.0u"minute"
    b = r.boil
    b === nothing && return (stand, T, chill)
    steps = b.boil_steps
    steps === nothing && return (stand, T, chill)
    k = _boil_step(steps)
    k == 0 && return (stand, T, chill)
    for j in (k + 1):lastindex(steps)
        s = steps[j]
        st, et = s.step_time, s.end_temperature
        t = st === nothing ? 0.0u"minute" : _bj_time(st)
        e = et === nothing ? nothing : _bj_temperature(et)
        if e !== nothing && e ≥ 60u"°C"
            stand += t
            T = e
        else
            chill += t
        end
    end
    return (stand, T, chill)
end

# the concentration of an ion of a water addition, zero when it is not given
_ion(::Nothing) = 0.0u"mg/L"
_ion(x::BJ.ConcentrationType) = _bj_concentration(x)

# the weight of a water addition in the mixture: its volume in litres
_water_weight(::Nothing) = 1.0
_water_weight(v::BJ.VolumeType) = ustrip(u"L", _bj_volume(v))

# the water profile of the water additions of a recipe (mixed by their amounts), or nothing;
# when one of them has no amount, they all weigh the same
function _water_profile(r::BJ.RecipeType)::Union{Nothing, WaterProfile}
    ws = r.ingredients.water_additions
    (ws === nothing || isempty(ws)) && return nothing
    equal = false
    for w in ws
        w.amount === nothing && (equal = true)
    end
    total = 0.0
    ca, mg, na, cl, so4, hco3 = 0.0u"mg/L", 0.0u"mg/L", 0.0u"mg/L", 0.0u"mg/L", 0.0u"mg/L", 0.0u"mg/L"
    for w in ws
        wt = equal ? 1.0 : _water_weight(w.amount)
        total += wt
        ca += wt * _ion(w.calcium)
        mg += wt * _ion(w.magnesium)
        na += wt * _ion(w.sodium)
        cl += wt * _ion(w.chloride)
        so4 += wt * _ion(w.sulfate)
        # (carbonate as the bicarbonate with the same alkalinity)
        hco3 += wt * (_ion(w.bicarbonate) + 2 * 61.016 / 60.008 * _ion(w.carbonate))
    end
    return WaterProfile(; calcium = ca / total, magnesium = mg / total, sodium = na / total,
                        chloride = cl / total, sulfate = so4 / total, bicarbonate = hco3 / total)
end

# The salt or acid of the name of a water agent: the names each salt goes by, in lower case,
# and the strength of an acid read from its name (e.g. "Lactic acid 88%").
const _SALT_NAMES = ((Gypsum, ("gypsum", "calcium sulfate", "caso4")),
                     (CalciumChloride, ("calcium chloride", "cacl")),
                     (EpsomSalt, ("epsom", "magnesium sulfate", "mgso4")),
                     (MagnesiumChloride, ("magnesium chloride", "mgcl")),
                     (BakingSoda, ("baking soda", "sodium bicarbonate", "nahco3")),
                     (TableSalt, ("table salt", "sodium chloride", "canning salt",
                                  "kosher salt", "nacl")),
                     (Chalk, ("chalk", "calcium carbonate", "caco3")),
                     (SlakedLime, ("slaked lime", "pickling lime", "calcium hydroxide",
                                   "ca(oh)2")))

# the percentage a name gives, as in "Lactic acid 88%" or "phosphoric acid 10 %", or nothing
# (read byte by byte, as the WebAssembly build has no regular expressions)
function _percentage(n::String)::Union{Nothing, PctQ}
    b = codeunits(n)
    for k in eachindex(b)
        b[k] == UInt8('%') || continue
        j = k - 1
        while j ≥ 1 && _isspace(b[j])
            j -= 1
        end
        last = j
        while j ≥ 1 && _isdigit(b[j])
            j -= 1
        end
        j == last && continue                        # no digits before the per cent
        if j ≥ 2 && b[j] == UInt8('.') && _isdigit(b[j - 1])
            j -= 1
            while j ≥ 1 && _isdigit(b[j])
                j -= 1
            end
        end
        x, _ = Parsers.parsefloat(Float64, b, j + 1, last)
        return x * u"percent"
    end
    return nothing
end

#     _on_water_agent(f, name)
#
# `f` of the salt or acid of the name of a water agent (gypsum, calcium chloride, lactic
# acid, ...), or `nothing` when the name is not one of them. Each branch calls `f` on a
# concrete type, as the closed sets of `src/closed.jl` do, so that a table of the salts by
# their names is not read at run time.
@eval function _on_water_agent(f, name::AbstractString)
    n = lowercase(String(name))
    $([Expr(:&&, foldr((a, b) -> Expr(:||, a, b), [:(occursin($w, n)) for w in words]),
            :(return f(Salt($S(); name)))) for (S, words) in _SALT_NAMES]...)
    strength = _percentage(n)
    occursin("lactic", n) &&
        return f(Acid(strength === nothing ? LacticAcid() : LacticAcid(; strength); name))
    if occursin("phosphoric", n)
        # (densities between water and the 85% solution, 1.685 g/mL)
        a = strength === nothing ? PhosphoricAcid() :
            PhosphoricAcid(; strength,
                           density = (1 + 0.685 * ustrip(u"percent", strength) / 85) * u"g/mL")
        return f(Acid(a; name))
    end
    return nothing
end

# the salt or acid of the name of a water agent, or `nothing` (natively)
_water_agent(name::AbstractString) = _on_water_agent(identity, name)

#     _same_lot(a, b)
#
# Whether the ingredients `a` and `b` are the same one, so that their additions share a lot:
# `a` is of a concrete type, so that the comparison is resolved when the code is compiled
# (`==` of two values of an abstract type is not). A salt or an acid built from the name of a
# water agent is given by its name and its solution.
_same_lot(x::Fermentable, b::AbstractIngredient) =
    b isa Fermentable && x.name == b.name && x.kind === b.kind && x.yield == b.yield &&
    x.color == b.color && x.moisture == b.moisture && x.di_ph == b.di_ph &&
    x.buffering == b.buffering
_same_lot(x::Hop, b::AbstractIngredient) =
    b isa Hop && x.name == b.name && x.alpha == b.alpha && x.form === b.form
_same_lot(x::Culture, b::AbstractIngredient) =
    b isa Culture && x.name == b.name && x.attenuation == b.attenuation && x.kind === b.kind &&
    x.form === b.form
_same_lot(x::Salt{S}, b::AbstractIngredient) where {S} = b isa Salt{S} && x.name == b.name
_same_lot(x::Acid{A}, b::AbstractIngredient) where {A} =
    b isa Acid{A} && x.name == b.name && x.acid.strength == b.acid.strength &&
    x.acid.density == b.acid.density

# the name of an ingredient, resolved over the ingredients of BrewQuiver
@inline _ingredient_name(i::AbstractIngredient) = _on_ingredient(_name_of, i)
_name_of(i::AbstractIngredient) = i.name

# the lot of the ingredient `i` among `order`, or 0 when it has none yet; `i` is resolved
# first, so that neither the search nor the comparisons call on a value of an abstract type
@inline _lot_of(order::Vector{AbstractIngredient}, i::AbstractIngredient) =
    _on_ingredient(x -> _lot_index(order, x), i)
function _lot_index(order::Vector{AbstractIngredient}, i::AbstractIngredient)
    for k in eachindex(order)
        _on_ingredient(x -> _same_lot(x, i), order[k]) && return k
    end
    return 0
end

# the sum of two amounts of the same lot: two masses or two counts
_sum_amounts(a::KgQ, b::KgQ) = a + b
_sum_amounts(a::Float64, b::Float64) = a + b
_sum_amounts(a, b) = _fail(() -> "an ingredient is added both by mass and by count")

# the share of a lot that an addition takes: all of it when it is the only one, else its
# mass, or its count over the total
function _share(m::Union{KgQ, Float64}, total::Union{KgQ, Float64}, only::Bool)
    only && return nothing
    m isa KgQ && return m
    total isa Float64 && return m / total
    return _fail(() -> "an ingredient is added both by mass and by count")
end

# the longest steep of the additions after the boil, which sets the stand
function _longest_steep(adds::Vector{_Add})
    longest = 0.0u"minute"
    for a in adds
        t = a.timing
        t isa _Steep && t.time > longest && (longest = t.time)
    end
    return longest
end

# the additions with their steeps placed in the stand: one steeping at least as long as the
# stand is added at the end of the boil, the others during the stand
function _place_steeps(adds::Vector{_Add}, stand::MinQ, boil_time::MinQ)
    out = _Add[]
    for a in adds
        t = a.timing
        if t isa _Steep
            push!(out, _Add(a.ingredient, a.amount, a.stage,
                            t.time ≥ stand ? Remaining(0u"minute") :
                            At(boil_time + stand - t.time)))
        else
            push!(out, a)
        end
    end
    return out
end

# the mash rest of a rest, with the conversion of the mash
_mashrest(rest::_Rest, conversion::Float64) =
    MashRest(temperature = rest.temperature, time = rest.time, conversion = conversion)

# the node a rest starts from: the mash before it, or the mash with its decoction back
_rest_source(rests::Vector{_Rest}, k::Int) =
    k == 1 ? :mash : rests[k].kind === :decoction ? _sym("mash_", k, "_in") : _sym("mash_", k - 1)

# the evaporation rate of the kettle: the boil rate of its vessel (a volume per hour, as a
# BeerJSON equipment gives it), or the one the pre-boil volume and the batch size imply, or
# 4 L/h
_boil_rate(ev::typeof(1.0u"L/hr"), pre_boil, batch::LQ, loss::LQ, boil_time::MinQ) = ev
_boil_rate(::typeof(1.0u"hr^-1"), pre_boil, batch::LQ, loss::LQ, boil_time::MinQ) =
    _fail(() -> "the boil rate of the kettle of a recipe is a volume per hour")
_boil_rate(::Nothing, ::Nothing, batch::LQ, loss::LQ, boil_time::MinQ) = 4.0u"L/hr"
_boil_rate(::Nothing, pre_boil::LQ, batch::LQ, loss::LQ, boil_time::MinQ) =
    max(0.0u"L/hr", uconvert(u"L/hr", (pre_boil - batch - loss) / boil_time))

"""
    Quiver(recipe::RecipeType; equipment = nothing, calibration = NoCalibration(),
           mash_ratio = 3u"L/kg", attenuation = 75u"percent")

The quiver of a BeerJSON recipe: its ingredients as lots, the water, and the stages of the
mash tun (`:mash`, the rests `:mash_1`, `:mash_2`, ..., the grain beds of the sparges
`:grain_bed_1`, ...), the kettle (`:kettle`, `:wort`, `:chilled`), the fermentor
(`:fermentor`, `:beer`) and the packaging (`:packaging`, and `:packaged` when the recipe
gives a carbonation, by forced carbonation).

The mash steps of type infusion and temperature are rests ([`MashRest`](@ref)), the first
one converting the grain, with the water of their amounts; the sparge steps are batch
sparges. The volumes the recipe does not give are solved for its targets:

- the strike water, from the water to grain ratio of the first step, or else `mash_ratio`;
- the sparge water (one batch sparge when the recipe has no sparge step), for the pre-boil
  volume of the recipe (or else its batch size plus the evaporation and the kettle loss);
- the evaporation rate, from the `equipment`, or else from the pre-boil volume and the
  batch size;
- the kettle loss, from the `equipment`, or else so that the batch size reaches the
  fermentor.

The `equipment` (a BeerJSON `EquipmentType`) is attached to the vessels `:mashtun`,
`:kettle` and `:fermentor` (see [`Vessel`](@ref) and [`equip!`](@ref)), giving the grain
absorption, dead spaces and losses, the boil rate, the capacities and the drain rates; the
evaporation rate and kettle loss solved for the recipe are attached to the kettle. The `calibration` ([`NoCalibration`](@ref)
or [`BrewhouseEfficiency`](@ref)) sets the conversion of the mash. Cultures without
attenuation get the apparent attenuation of the recipe's original and final gravities, or
else `attenuation`, with a warning.

The timings of the additions follow BeerJSON (format 3.0): in the boil, `time` counts back
from the end of the boil ([`Remaining`](@ref)), and an addition with only a `duration`
steeps after the boil, in a stand (see [`Boil`](@ref)); in the mash, the
fermentation and the packaging, `time` counts forward from the start of the step
([`At`](@ref)), and an addition with only a `duration` stays until the end of the step.
A [`Library`](@ref) given as `library` completes the additions with its records of the same
name: the moisture of fermentables, the form of hops added without one (pellets otherwise),
and the attenuation of cultures that have none (after the attenuation of the recipe's
gravities).

The water additions of the recipe give the [`WaterProfile`](@ref) of its water, and its
miscellaneous additions of type "water agent" that name a brewing salt or acid (gypsum,
calcium chloride, Epsom salt, baking soda, chalk, lactic or phosphoric acid, ...) become
[`Salt`](@ref) and [`Acid`](@ref) lots, added to the mash, or to the sparge of the mash step
they give; see [`mash_ph`](@ref). The distilled water pH of fermentables is taken from their
records, or the `library`.

Hops added to the mash are taken as first wort hops, boiling for the whole boil; hops
added to the boil earlier than the boil starts (as in documents converted from BeerXML
before the importer of BeerJSON was fixed) are taken as dry hops, with a warning.
The strike water, unless the first step gives its infusion temperature, is at the strike
temperature (`strike_temperature`) that brings the grain to the first step; the grain added
to the mash is at the grain temperature of the mash, or else 20 °C (a grain temperature of
0 °C, or not below the first step, is taken as not given, with a warning). Infusion steps
without an amount get the water that raises the mash to their temperature
(`infusion_volume`); decoction steps boil the volume of mash they give (or the fraction
that reaches their temperature) for their ramp time, or else `decoction_time`, in the
kettle, evaporating 10% of their volume per hour, and return it to the mash tun (`:decoction_k`, `:decoction_k_boiled`,
`:mash_k_in`). The boil steps after the boil give a stand (at the temperature they end at,
or else `stand_temperature`) and the time of the chilling; additions steeping after the
boil set the length of the stand. Miscellaneous and water additions are not used yet.
Souring steps are not supported yet.

The recipe's name, its author (with its coauthor after it) and its `created` date become the
brew's own name, author and date (see [`brewname`](@ref)), which the files of quivers keep.

Building the quiver of a recipe compiles to WebAssembly, with a `library` as well: see
"WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md).
"""
function Quiver(r::BJ.RecipeType; equipment::Union{Nothing, BJ.EquipmentType} = nothing,
                calibration::AbstractCalibration = NoCalibration(),
                mash_ratio = 3u"L/kg", attenuation = 75u"percent",
                decoction_time = 15u"minute", stand_temperature = 80u"°C",
                library = nothing)
    ratio = uconvert(u"L/kg", float(mash_ratio))
    default_attenuation = _fraction(attenuation)
    decoction = _minutes(decoction_time)
    stand_default = _temperature(stand_temperature)

    vessels = _equipment(equipment)
    kv = get(vessels, :kettle, Vessel(name = "Kettle"))
    batch = _bj_volume(r.batch_size)
    boil = r.boil
    boil_time = boil === nothing ?
        (_warn(() -> "$(repr(r.name)) has no boil: boiling 60 minutes"); 60.0u"minute") :
        _bj_time(boil.boil_time)
    og, fg = _bj_gravity(r.original_gravity), _bj_gravity(r.final_gravity)
    att = og !== nothing && fg !== nothing ? _fraction(apparent_attenuation(og, fg)) : nothing
    # (the cultures without attenuation: the recipe's gravities, the library, or the default)
    cultures_without = false
    cultures = r.ingredients.culture_additions
    if cultures !== nothing
        for a in cultures
            if a.attenuation === nothing && _library_culture(library, a.name) === nothing
                cultures_without = true
                break
            end
        end
    end
    if cultures_without && att === nothing
        _warn(() -> "$(repr(r.name)): cultures without attenuation are taken with $attenuation")
    end
    raw = _additions(r, boil_time, att, default_attenuation, library)
    isempty(raw) && _fail(() -> "the recipe $(repr(r.name)) has no ingredients")

    # the stand after the boil: from the boil steps, or the longest steep of the additions;
    # an addition steeping less than the stand is added during it
    boiled, stand_T, chill_time = _boil_steps(r)
    stand = max(boiled, _longest_steep(raw))
    adds = _place_steeps(raw, stand, boil_time)

    # volumes and rates
    kettle_loss = kv.dead_space
    loss_given = something(kettle_loss, 0.0u"L")
    pre_boil_size = boil === nothing ? nothing : _bj_volume(boil.pre_boil_size)
    rate = _boil_rate(kv.evaporation, pre_boil_size, batch, loss_given, boil_time)
    pre_boil = something(pre_boil_size, batch + loss_given + rate * boil_time)
    Tferm, tferm = _fermentation(r)
    conv = r.efficiency.conversion
    conversion = conv === nothing ? 0.95 : _fraction(_bj_percent(conv))

    q = Quiver()
    # the brew's own line, as the recipe carries it (see `brewname`)
    brewname!(q, r.name)
    brewauthor!(q, _authors(r))
    created = r.created
    created === nothing || brewdate!(q, created)
    taken = Set{Symbol}()

    # the lots: one per ingredient, with a transfer per addition
    order = AbstractIngredient[]
    labels = Symbol[]
    totals = Union{KgQ, Float64}[]
    lots = Int[]                     # the lot of each addition
    for a in adds
        k = _lot_of(order, a.ingredient)
        if k == 0
            push!(order, a.ingredient)
            push!(labels, _label(_ingredient_name(a.ingredient), taken))
            push!(totals, a.amount)
            k = length(order)
        else
            totals[k] = _sum_amounts(totals[k], a.amount)
        end
        push!(lots, k)
    end
    for k in eachindex(order)
        _on_ingredient(order[k]) do i
            add!(q, labels[k], i => totals[k])
        end
    end
    grist = 0.0u"kg"
    mashed = false
    for a in adds
        i = a.ingredient
        if a.stage === :mash && i isa Fermentable
            mashed = true
            m = a.amount
            !soluble(i) && m isa KgQ && (grist += m)
        end
    end

    # the stages
    stage_node = Dict{Symbol, Symbol}(:boil => :kettle, :fermentation => :fermentor,
                                      :package => :packaging)
    wp = _water_profile(r)
    Tg = mashed ? _grain_temperature(r) : 20.0u"°C"
    rests, sparges = mashed ? _mash_steps(r, grist, ratio, decoction, Tg) :
                     (_Rest[], _Sparge[])
    if mashed
        for j in eachindex(adds)
            a = adds[j]
            (a.stage === :mash && a.ingredient isa Fermentable) || continue
            k = lots[j]
            q[labels[k]] = with_temperature(q[labels[k]].initial, Tg)
        end
        stage_node[:mash] = :mash
        w1 = rests[1].water
        w1 === nothing && _fail(() -> "the first rest of the mash has no water")
        add!(q, :strike_water, water(w1; temperature = rests[1].water_temperature, profile = wp))
        for k in eachindex(rests)
            w = rests[k].water
            k > 1 && w !== nothing &&
                add!(q, _sym("infusion_", k), water(w; temperature = rests[k].water_temperature,
                                                   profile = wp))
        end
        isempty(sparges) && push!(sparges, _Sparge(nothing, 76.0u"°C"))
        for k in eachindex(sparges)
            s = sparges[k]
            add!(q, _sym("sparge_water_", k), water(something(s.amount, 0.0u"L");
                                                    temperature = s.temperature, profile = wp))
        end
        add!(q, :mash; vessel = :mashtun)
        for k in eachindex(rests)
            decocted = rests[k].kind === :decoction
            decocted && add!(q, _sym("mash_", k, "_in"); vessel = :mashtun)
            add!(q, _sym("mash_", k); vessel = :mashtun)
            decocted && add!(q, _sym("decoction_", k), _sym("decoction_", k, "_boiled");
                             vessel = :kettle)
        end
        for k in eachindex(sparges)
            add!(q, _sym("grain_bed_", k); vessel = :mashtun)
        end
        # the water agents of a mash step: to the mash, or to the sparge of a sparge step
        ms = r.mash
        if ms !== nothing
            nsparge = 0
            for k in eachindex(ms.mash_steps)
                if ms.mash_steps[k].type.value == "sparge"
                    nsparge += 1
                    stage_node[_sym("mash_step_", k)] = _sym("grain_bed_", nsparge)
                else
                    stage_node[_sym("mash_step_", k)] = :mash
                end
            end
        end
    else
        add!(q, :boil_water, water(pre_boil; profile = wp))
    end
    add!(q, :kettle, :wort, :chilled; vessel = :kettle)
    add!(q, :fermentor, :beer; vessel = :fermentor)
    add!(q, :packaging; vessel = :package)
    r.carbonation === nothing || add!(q, :packaged; vessel = :package)

    # the additions
    for k in eachindex(order)
        n = 0
        for j in eachindex(adds)
            lots[j] == k && (n += 1)
        end
        for j in eachindex(adds)
            lots[j] == k || continue
            a = adds[j]
            # all of the lot for its only addition, else the amount of each
            amount = _share(a.amount, totals[k], n == 1)
            t = a.timing
            remaining = t isa Remaining ? t.time : nothing
            at = t isa At ? t.time : nothing
            node = get(stage_node, a.stage, nothing)
            node === nothing && !(order[k] isa Union{Salt, Acid}) &&
                _fail(() -> "the stage $(a.stage) of an addition of " *
                            "$(repr(_ingredient_name(order[k]))) has no node in the quiver " *
                            "of $(repr(r.name))")
            connect!(q, labels[k] => something(node, :kettle), Transfer(amount; remaining, at))
        end
    end

    # the mash and the sparges
    # the equipment: what the arrows leaving the stages of each vessel take
    haskey(vessels, :mashtun) && equip!(q, :mashtun, vessels[:mashtun])
    kettle = _with_evaporation(kv, rate)
    equip!(q, :kettle, kettle)
    haskey(vessels, :fermentor) && equip!(q, :fermentor, vessels[:fermentor])
    if mashed
        connect!(q, :strike_water => :mash)
        water_before = 0.0u"L"
        for k in eachindex(rests)
            rest = rests[k]
            if rest.kind === :decoction
                # a part of the mash is boiled and returned, to raise it to the next rest
                prev, pot = _sym("mash_", k - 1), _sym("decoction_", k)
                boiled_pot = _sym("decoction_", k, "_boiled")
                d = rest.decoction
                f = d === nothing ?
                    _decoction_fraction(rests[k - 1].temperature, rest.temperature) :
                    clamp(float(uconvert(NoUnits, d / mash_volume(water_before, grist))), 0.0, 1.0)
                connect!(q, prev => pot, Transfer(f))
                connect!(q, prev => _rest_source(rests, k))
                # (a pot of thick mash evaporates little: a rate relative to its volume)
                connect!(q, pot => boiled_pot, Boil(time = something(rest.decoction_time, decoction),
                                                    evaporation = DECOCTION_EVAPORATION))
                connect!(q, boiled_pot => _rest_source(rests, k))
            end
            w = rest.water
            k > 1 && w !== nothing && connect!(q, _sym("infusion_", k) => _rest_source(rests, k))
            w === nothing || (water_before += w)
            connect!(q, _rest_source(rests, k) => _sym("mash_", k), _mashrest(rest, conversion))
        end
        prev = _sym("mash_", length(rests))
        drain = Drain()
        connect!(q, prev => :kettle, drain)
        for k in eachindex(sparges)
            bed = _sym("grain_bed_", k)
            connect!(q, prev => bed)
            connect!(q, _sym("sparge_water_", k) => bed)
            connect!(q, bed => :kettle, drain)
            prev = bed
        end
    else
        connect!(q, :boil_water => :kettle)
    end

    # the boil, the fermentation and the packaging
    connect!(q, :kettle => :wort, Boil(time = boil_time, stand = stand,
                                        stand_temperature = something(stand_T, stand_default)))
    connect!(q, :wort => :chilled, Chill(temperature = Tferm, time = chill_time))
    connect!(q, :chilled => :fermentor, Drain())
    has_culture = false
    for a in adds
        a.ingredient isa Culture && a.stage === :fermentation && (has_culture = true)
    end
    connect!(q, :fermentor => :beer,
             Ferment(temperature = Tferm, time = tferm,
                     attenuation = has_culture ? nothing : something(att, default_attenuation)))
    connect!(q, :beer => :packaging, Drain())
    carbonation = r.carbonation
    carbonation === nothing ||
        connect!(q, :packaging => :packaged, Carbonate(carbonation * u"volsCO2"))

    # solving for the volumes not given, and the calibration
    free = 0
    for s in sparges
        s.amount === nothing && (free += 1)
    end
    solve_sparge = mashed && free > 0
    solve_loss = kettle_loss === nothing
    target = _fraction(_bj_percent(r.efficiency.brewhouse))
    sparge, loss = 0.0u"L", 0.0u"L"
    for _ in 1:50
        res = brew(q)
        moved = false
        if solve_sparge
            δ = pre_boil - volume(res[:kettle])
            new = max(0.0u"L", sparge + δ)
            moved |= abs(new - sparge) > 1e-6u"L"
            sparge = new
            for k in eachindex(sparges)
                s = sparges[k]
                s.amount === nothing &&
                    (q[_sym("sparge_water_", k)] = water(sparge / free; temperature = s.temperature,
                                                         profile = wp))
            end
        end
        if solve_loss
            new = max(0.0u"L", volume(res[:chilled]) - batch)
            moved |= abs(new - loss) > 1e-6u"L"
            loss = new
            equip!(q, :kettle, _with_dead_space(kettle, loss))
        end
        if calibration isa BrewhouseEfficiency && mashed
            e = _brewhouse_efficiency(res, q)
            adjusted = clamp(conversion * target / e, 0.0, 1.0)
            moved |= abs(adjusted - conversion) > 1e-9
            conversion = adjusted
            for k in eachindex(rests)
                q[_rest_source(rests, k) => _sym("mash_", k)] = _mashrest(rests[k], conversion)
            end
        end
        moved || break
    end
    brewed = brew(q)
    if solve_sparge && iszero(sparge)
        _warn(() -> "$(repr(r.name)): the runnings without sparge exceed the pre-boil volume " *
                    "of $(round(u"L", pre_boil; digits = 2))")
    elseif !solve_sparge && !isapprox(volume(brewed[:kettle]), pre_boil; rtol = 0.02)
        _warn(() -> "$(repr(r.name)): the water of the recipe gives " *
                    "$(round(u"L", volume(brewed[:kettle]); digits = 2)) in the kettle, for a " *
                    "pre-boil volume of $(round(u"L", pre_boil; digits = 2))")
    end
    if !isapprox(volume(brewed[:fermentor]), batch; rtol = 0.02)
        _warn(() -> "$(repr(r.name)): $(round(u"L", volume(brewed[:fermentor]); digits = 2)) " *
                    "reach the fermentor, for a batch size of $(round(u"L", batch; digits = 2))")
    end
    if calibration isa BrewhouseEfficiency && conversion ≥ 1.0
        _warn(() -> "$(repr(r.name)): the brewhouse efficiency of " *
                    "$(round(100target; digits = 1))% is not reached even with full conversion")
    end
    return q
end

"""
    brewhouse_efficiency(res::BrewResult, q::Quiver; into = :fermentor)

The extract reaching the node `into` (dissolved, plus the extract equivalent of its alcohol)
over the potential extract of the fermentables of the lots of `q` that reach it through the
mash or the boil, i.e. all the fermentables of the lots except those transferred straight
into `into` or after it.
"""
brewhouse_efficiency(res::BrewResult, q::Quiver; into::Symbol = :fermentor) =
    _brewhouse_efficiency(res, q; into)

function _brewhouse_efficiency(res, q; into = :fermentor)
    l = liquid(res[into])
    got = l.extract + 2.0665 * l.alcohol
    later = Set(descendants(q, into))
    potential = 0.0u"kg"
    for n in nodes(q)
        isempty(predecessors(q, n)) || continue
        for s in solids(q[n].initial)
            s isa Addition{Fermentable, KgQ} || continue
            # the share of the lot sent to the mash or the boil, not straight to `into`
            # or after it
            direct = 0.0u"kg"
            for d in successors(q, n)
                d in later || continue
                for a in res[n => d], x in solids(a.moved)
                    x isa Addition{Fermentable, KgQ} &&
                        _same_lot(x.ingredient, s.ingredient) && (direct += x.amount)
                end
            end
            f = 1 - float(uconvert(NoUnits, direct / s.amount))
            f > 0 || continue
            potential += f * potential_extract(s.amount, s.ingredient.yield;
                                               moisture = s.ingredient.moisture)
        end
    end
    return iszero(potential) ? 0.0 : float(uconvert(NoUnits, got / potential))
end
