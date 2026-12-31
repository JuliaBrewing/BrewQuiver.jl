# The probes of the WebAssembly build: small entry points with scalar or String arguments
# and a Float64 result, compiled with WasmTarget.jl and compared with native Julia. See
# README.md.

using Unitful, UnitfulBrewing, BrewingFormulas, BrewQuiver, WasmTarget
import BeerJSON

# the Tinseth IBU of `g` grams of hops of `alpha` percent alpha acids, boiled `minutes` in
# `litres` of wort of gravity `sg`
p1(g::Float64, alpha::Float64, sg::Float64, minutes::Float64, litres::Float64) =
    ustrip(u"IBU", ibu(g * u"g", alpha * u"percent", sg * u"sg", minutes * u"minute", litres * u"L"))

# the single batch of examples/single_batch.jl, with `pale_kg` of pale malt
function build_quiver(pale_kg::Float64)
    pale     = Fermentable("Pale ale malt"; yield = 80u"percent", color = 3u"°L")
    crystal  = Fermentable("Crystal 60"; yield = 74u"percent", color = 60u"°L")
    goldings = Hop("East Kent Goldings"; alpha = 5u"percent")
    ale      = Culture("English ale"; attenuation = 75u"percent")
    dextrose = Fermentable("Corn sugar"; kind = :sugar, yield = 100u"percent", color = 0u"SRM",
                           moisture = 0)
    q = Quiver()
    add!(q, :pale, pale => pale_kg * u"kg")
    add!(q, :crystal, crystal => 0.3u"kg")
    add!(q, :goldings, goldings => 50u"g")
    add!(q, :yeast, ale => 1)
    add!(q, :strike_water, water(16u"L"; temperature = 75u"°C"))
    add!(q, :sparge_water, water(14u"L"; temperature = 80u"°C"))
    add!(q, :priming_sugar, dextrose => 110u"g")
    add!(q, :mash, :rested, :grain_bed; vessel = :mashtun)
    add!(q, :kettle, :wort, :chilled; vessel = :kettle)
    add!(q, :fermentor, :beer; vessel = :fermentor)
    add!(q, :bottling, :bottles; vessel = :bottles)
    equip!(q, :mashtun, Vessel(name = "Cooler", capacity = 36u"L", absorption = 1.0u"L/kg",
                               dead_space = 0.5u"L", drain_rate = 1u"L/minute"))
    equip!(q, :kettle, Vessel(name = "Kettle", capacity = 36u"L", evaporation = 4u"L/hr",
                              dead_space = 1u"L", drain_rate = 1.5u"L/minute"))
    equip!(q, :fermentor, Vessel(name = "Bucket", capacity = 30u"L", dead_space = 1u"L"))
    connect!(q, [:strike_water, :pale, :crystal] => :mash)
    connect!(q, :mash => :rested, MashRest(temperature = 67u"°C", time = 60u"minute"))
    connect!(q, :rested => :kettle, Drain())
    connect!(q, :rested => :grain_bed)
    connect!(q, :sparge_water => :grain_bed)
    connect!(q, :grain_bed => :kettle, Drain())
    connect!(q, :goldings => :kettle, Transfer(30u"g"; remaining = 60u"minute"))
    connect!(q, :goldings => :kettle, Transfer(20u"g"; remaining = 10u"minute"))
    connect!(q, :kettle => :wort, Boil(time = 60u"minute"))
    connect!(q, :wort => :chilled, Chill(temperature = 20u"°C", time = 25u"minute"))
    connect!(q, :chilled => :fermentor, Drain())
    connect!(q, :yeast => :fermentor)
    connect!(q, :fermentor => :beer, Ferment(temperature = 20u"°C", time = 14u"d"))
    connect!(q, [:priming_sugar] => :bottling)
    connect!(q, :beer => :bottling, Drain())
    connect!(q, :bottling => :bottles, Prime(sugar = CornSugar()))
    brewname!(q, "Single batch")
    brewauthor!(q, "BrewQuiver")
    brewdate!(q, "2026-05-08")
    return q
end

# the original gravity, in sg, of the chilled wort of a brew
og_chilled(q::Quiver) = ustrip(u"sg", original_gravity(brew(q)[:chilled]))

# the original gravity of the chilled wort of the single batch, built and brewed
p2(pale_kg::Float64) = og_chilled(build_quiver(pale_kg))

# the same, read from a file of quivers
p3(json::String) = og_chilled(readjson(Quiver, IOBuffer(json)))

# a brew with models that are not the default ones: a set of models is one type whatever the
# models in it (`Models` in src/brew.jl), so this is the same brew as p2's, with each model
# resolved where it is used; the bitterness, the colour and the alcohol all change with it
function p13(pale_kg::Float64)
    ms = Models(; gravity = SugarGravity(), bitterness = Rager(), color = Daniels(),
                abv = SimpleABV())
    res = brew(build_quiver(pale_kg); models = ms)
    c = res[:bottles]
    # each model resolved where it is used, the equivalence once for everything under it
    return BrewQuiver._on_gravity(ms.gravity) do eq
        ustrip(u"sg", original_gravity(c; eq)) +
        ustrip(u"IBU", ibu(c; eq)) +
        ustrip(u"SRM", BrewQuiver._on_color(m -> srm(m, c; eq), ms.color)) +
        ustrip(u"percent", BrewQuiver._on_abv(m -> abv(m, c; eq), ms.abv))
    end
end

# the probes: name, function, argument types, and the arguments to compare with native
# the OG after scaling the pale malt by `factor` and brewing again with `rebrew!`
function p4(factor::Float64)
    q = build_quiver(4.5)
    res = brew(q)
    q[:pale] = factor * q[:pale].initial
    rebrew!(res, q, :pale)
    return ustrip(u"sg", original_gravity(res[:chilled]))
end

# the length of the brew day (the makespan of the timeline), in minutes, starting at `start`
# minutes
p5(start::Float64) = ustrip(u"minute", makespan(timeline(build_quiver(4.5); start = start * u"minute")))

# the mass of pale malt, in kg, that `solve!` finds for an original gravity `og` (in sg),
# keeping the proportions of the grain bill
function p6(og::Float64)
    q = build_quiver(4.5)
    solve!(q, :fermentor => gravity => og * u"sg"; vary = Amount(:pale, :crystal))
    return ustrip(u"kg", total_mass(q[:pale].initial))
end

# the same for a target given by the names of its measure and of the unit of its goal, as a
# graphical application gives them (e.g. "gravity", 12.5, "plato")
function p7(measure::String, value::Float64, unit::String)
    q = build_quiver(4.5)
    solve!(q, Target[Target(:fermentor, measure, value, unit)]; vary = Amount(:pale, :crystal))
    return ustrip(u"kg", total_mass(q[:pale].initial))
end

# the estimated pH of the mash of the single batch, with `pale_kg` of pale malt
p8(pale_kg::Float64) = mash_ph(brew(build_quiver(pale_kg))[:mash])

# the single batch with its water treated: a lot of gypsum and one of lactic acid, in the
# mash (a lot of a salt or of an acid holds its ions dissolved, so the node is water)
function build_water_quiver(gypsum_g::Float64)
    q = build_quiver(4.5)
    add!(q, :gypsum, Salt(Gypsum()) => gypsum_g * u"g")
    add!(q, :lactic, Acid(LacticAcid()) => 2u"mL")
    connect!(q, [:gypsum, :lactic] => :mash)
    return q
end

# the estimated pH of that mash, with `gypsum_g` grams of gypsum
p11(gypsum_g::Float64) = mash_ph(brew(build_water_quiver(gypsum_g))[:mash])

# the sulfate of that mash, in mg/L, after writing the quiver to the text of its file and
# reading it back
function p12(gypsum_g::Float64)
    io = IOBuffer()
    writejson(io, build_water_quiver(gypsum_g))
    q = readjson(Quiver, IOBuffer(String(take!(io))))
    return ustrip(u"mg/L", profile(brew(q)[:mash]).sulfate)
end

# a digest of `s`, as a probe returns a number: its FNV-1a hash, in the 52 bits of the
# significand of a Float64, so that the comparison with native is exact
const _FNV = 0xcbf29ce484222325
digest(s::String) = _finish(_hash(_FNV, s))
_finish(h::UInt64) = Float64(h & 0x000fffffffffffff)
function _hash(h::UInt64, s::String)
    for c in codeunits(s)
        h = (h ⊻ c) * 0x00000100000001b3
    end
    return h
end
function _hash(h::UInt64, x::Float64)
    u = reinterpret(UInt64, x)
    for k in 0:8:56
        h = (h ⊻ ((u >> k) & 0xff)) * 0x00000100000001b3
    end
    return h
end

# the file of quivers of a quiver read from `json` and written again, as a GUI saves what it
# opened: the digest of its text
function p9(json::String)
    q = readjson(Quiver, IOBuffer(json))
    io = IOBuffer()
    writejson(io, q)
    return digest(String(take!(io)))
end

# the same with the values of the brew, read back again: the original gravity of the chilled
# wort of the quiver of the file written
function p10(json::String)
    q = readjson(Quiver, IOBuffer(json))
    io = IOBuffer()
    writejson(io, q; results = brew(q))
    return og_chilled(readjson(Quiver, IOBuffer(String(take!(io)))))
end

# The import of a BeerJSON recipe, as a web version does it: the host reads the file the user
# picks as text, `BeerJSON.fromjsontext` reads the document, and `Quiver` builds the quiver of
# its first recipe.
function recipe_of(json::String)
    doc = BeerJSON.fromjsontext(BeerJSON.BeerJSONParser, json)
    rs = doc.beerjson.recipes
    return rs === nothing || isempty(rs) ? nothing : first(rs)
end

# a digest of a quiver: the number of its nodes and arrows, the brew's own name, author and
# date, and the label, volume, mass and temperature of each node
function quiver_digest(q::Quiver)
    h = _hash(_hash(_FNV, Float64(length(nodes(q)))), Float64(length(arrows(q))))
    h = _hash(_hash(_hash(h, brewname(q)), brewauthor(q)), brewdate(q))
    for n in nodes(q)
        c = q[n].initial
        h = _hash(_hash(h, String(n)), ustrip(u"L", volume(c)))
        h = _hash(_hash(h, ustrip(u"kg", total_mass(c))), ustrip(u"°C", temperature(c)))
    end
    return h
end

# the digest of the quiver of the first recipe of the document in `json`
function p14(json::String)
    r = recipe_of(json)
    r === nothing && return 0.0
    return _finish(quiver_digest(Quiver(r)))
end

# the same recipe with the conversion of its mash calibrated to its brewhouse efficiency,
# brewed: a digest of that efficiency and of the volume, the original gravity, the alcohol,
# the bitterness and the color of the chilled wort, of the fermentor and of the beer
function p15(json::String)
    r = recipe_of(json)
    r === nothing && return 0.0
    q = Quiver(r; calibration = BrewhouseEfficiency())
    res = brew(q)
    h = _hash(quiver_digest(q), brewhouse_efficiency(res, q))
    for n in (:chilled, :fermentor, :beer)
        c = res[n]
        h = _hash(h, ustrip(u"L", volume(c)))
        h = _hash(h, ustrip(u"sg", original_gravity(c)))
        h = _hash(h, ustrip(u"percent", abv(c)))
        h = _hash(h, ustrip(u"IBU", ibu(c)))
        h = _hash(h, ustrip(u"SRM", srm(c)))
    end
    return _finish(h)
end

# what each lot of that recipe gives to its beer (`contributions`): a digest of the extract,
# the colour units and the iso-alpha acids of each lot, and of their shares
function p16(json::String)
    r = recipe_of(json)
    r === nothing && return 0.0
    q = Quiver(r; calibration = BrewhouseEfficiency())
    res = brew(q)
    h = _FNV
    for x in contributions(res, q, :beer)
        h = _hash(_hash(h, String(x.lot)), ustrip(u"kg", x.extract))
        h = _hash(_hash(h, x.color), ustrip(u"mg", x.isoalpha))
        h = _hash(_hash(_hash(h, x.extract_share), x.color_share), x.isoalpha_share)
    end
    return _finish(h)
end

# The import completed by an ingredient library, read from the text of another document, as
# a web version does it: the records of the library complete what the recipe does not carry
# (the moisture of a fermentable, the form of a hop, the attenuation of a culture).
function p17(lib_json::String, json::String)
    lib = Library(BeerJSON.fromjsontext(BeerJSON.BeerJSONParser, lib_json))
    r = recipe_of(json)
    r === nothing && return 0.0
    q = Quiver(r; library = lib)
    res = brew(q)
    h = _hash(quiver_digest(q), Float64(length(lib)))
    c = res[:beer]
    h = _hash(h, ustrip(u"sg", original_gravity(c)))
    h = _hash(h, ustrip(u"percent", abv(c)))
    return _finish(h)
end

p14_js(json::WasmTarget.WasmExternRef) = p14(WasmTarget.from_js_string(json))
p15_js(json::WasmTarget.WasmExternRef) = p15(WasmTarget.from_js_string(json))
p16_js(json::WasmTarget.WasmExternRef) = p16(WasmTarget.from_js_string(json))
p17_js(lib_json::WasmTarget.WasmExternRef, json::WasmTarget.WasmExternRef) =
    p17(WasmTarget.from_js_string(lib_json), WasmTarget.from_js_string(json))

# The texts of the sample documents of BeerJSON.jl that hold a recipe, which the probes of the
# importer are run on. Two are left out, whose quiver the importer refuses (see
# test/beerjson.jl): a recipe with a souring mash step, and one with no ingredients.
const NOT_IMPORTED = ("SourMash.json", "IrishMoss.json")
function recipe_texts()
    samples = joinpath(pkgdir(BeerJSON), "test", "samples")
    out = String[]
    for d in sort!(readdir(samples; join = true))
        isdir(d) || continue
        for name in sort!(readdir(d))
            (endswith(name, ".json") && !(name in NOT_IMPORTED)) || continue
            text = read(joinpath(d, name), String)
            recipe_of(text) === nothing || push!(out, text)
        end
    end
    return out
end
const RECIPE_TEXTS = recipe_texts()

# The BeerJSON document of an ingredient library, written by BrewQuiver itself: the records
# of ingredients of the sample recipes, with what their additions do not carry (the moisture
# and distilled water pH of a fermentable, the form of a hop, the attenuation of a culture).
# Its stock is a mass or a volume: the counts of an inventory are native only (see
# `_extra_count` in src/library.jl).
function library_json()
    lib = Library()
    push!(lib, Fermentable("Pilsner (2 Row) Ger"; yield = 81u"percent", color = 2u"°L",
                           moisture = 8u"percent", di_ph = 5.7); stock = 25u"kg")
    push!(lib, Fermentable("Vienna Malt"; yield = 78u"percent", color = 3.5u"°L",
                           moisture = 6u"percent", di_ph = 5.6))
    push!(lib, Hop("Hallertauer"; alpha = 4.8u"percent", form = :leaf); stock = 200u"g")
    push!(lib, Culture("German Ale"; attenuation = 80u"percent"); stock = 0.5u"L")
    path = tempname() * ".json"
    writejson(path, lib)
    return read(path, String)
end
const LIBRARY_JSON = library_json()

# A session, as a GUI holds one: the parti-gyle of examples/fullers_partigyle.jl, read from
# its file of quivers, then edited and brewed again. Its entries share a state, the quiver
# and its brew, kept between calls: `session_load` reads and brews it, `session_set` changes
# an input and calls `rebrew!`, `session_input` and `session_result` read the inputs and the
# results. Each one takes and returns Float64 (or the JSON, for `session_load`).
mutable struct SessionState
    q::typeof(Quiver())
    res::typeof(brew(Quiver()))
    recomputed::Vector{Symbol}      # the nodes recomputed by the last `rebrew!`
end
const SESSION = Ref{Union{Nothing, SessionState}}(nothing)

# the beers, and the arrows of the inputs: the blends (the share of a gyle in a beer) and the
# fermentation of the second gyle
const SESSION_BEERS = (:barley_wine, :esb, :pale_ale, :bitter)
const SESSION_BLENDS = (:bright1 => :esb, :bright2 => :esb, :bright3 => :pale_ale)
const SESSION_FERMENT = :fermentor2 => :beer2

# reads the quiver from the text of its file and brews it; the number of its nodes
function session_load(json::String)
    q = readjson(Quiver, IOBuffer(json))
    res = brew(q)
    SESSION[] = SessionState(q, res, Symbol[])
    return Float64(length(nodes(q)))
end

_session() = SESSION[]::SessionState

# the value of the input `i` in the quiver, in percent: the share of a gyle in a blend
# (1 to 3), or the attenuation of the second fermentation (4)
function session_input(i::Float64)
    s = _session()
    if 1 <= i <= 3
        a = only(s.q[SESSION_BLENDS[Int(i)]])::Transfer
        return 100 * (a.amount::Float64)
    end
    f = only(s.q[SESSION_FERMENT])::Ferment
    return 100 * something(f.attenuation, NaN)
end

# sets the input `i` to `value` percent, and brews again what depends on it; the number of
# nodes recomputed
function session_set(i::Float64, value::Float64)
    s = _session()
    if 1 <= i <= 3
        e = SESSION_BLENDS[Int(i)]
        s.q[e] = Transfer(value * u"percent")
    else
        e = SESSION_FERMENT
        f = only(s.q[e])::Ferment
        s.q[e] = Ferment(temperature = f.temperature, time = f.time, attenuation = value * u"percent")
    end
    rebrew!(s.res, s.q, e.first)
    s.recomputed = descendants(s.q, e.first)
    return Float64(length(s.recomputed))
end

# the quantity `k` of the beer `b` (1 to 4, as in SESSION_BEERS): its volume in L (1), original
# gravity in sg (2), ABV in percent (3), bitterness in IBU (4), color in SRM (5), whether
# the last `rebrew!` recomputed it (6: 1 or 0), and the red, green and blue of its color
# (7 to 9, in 0:255)
function session_result(b::Float64, k::Float64)
    s = _session()
    beer = SESSION_BEERS[Int(b)]
    c = s.res[beer]
    k == 1 && return ustrip(u"L", volume(c))
    k == 2 && return ustrip(u"sg", original_gravity(c))
    k == 3 && return ustrip(u"percent", abv(c))
    k == 4 && return ustrip(u"IBU", ibu(c))
    k == 5 && return ustrip(u"SRM", srm(c))
    k == 6 && return beer in s.recomputed ? 1.0 : 0.0
    return Float64(srm_rgb(srm(c))[Int(k) - 6])
end

session_load_js(json::WasmTarget.WasmExternRef) = session_load(WasmTarget.from_js_string(json))

# the entries of the session's module, with their argument types (as compiled: the JSON as a
# JavaScript string)
const SESSION_ENTRIES = [
    (name = "session_load", f = session_load_js, types = (WasmTarget.WasmExternRef,)),
    (name = "session_input", f = session_input, types = (Float64,)),
    (name = "session_set", f = session_set, types = (Float64, Float64)),
    (name = "session_result", f = session_result, types = (Float64, Float64)),
]

# the session's module, with all its entries
compile_session() = WasmTarget.compile(
    [WasmTarget.Entry(e.f, e.types; name = e.name) for e in SESSION_ENTRIES];
    config = WasmTarget.Config(exception_mode = :control))

# the file of quivers of the parti-gyle, made by examples/fullers_partigyle.jl (whose output
# is silenced), so that the session can't drift from the example
function partigyle_json()
    m = Module(:FullersPartigyle)
    redirect_stdout(devnull) do
        Base.include(m, joinpath(@__DIR__, "..", "examples", "fullers_partigyle.jl"))
    end
    return sprint(io -> writejson(io, Base.invokelatest(getproperty, m, :q)))
end

# the entries compiled for probes with String arguments: JavaScript passes a string as a host
# reference, which WasmTarget converts to a String
p3_js(json::WasmTarget.WasmExternRef) = p3(WasmTarget.from_js_string(json))
p9_js(json::WasmTarget.WasmExternRef) = p9(WasmTarget.from_js_string(json))
p10_js(json::WasmTarget.WasmExternRef) = p10(WasmTarget.from_js_string(json))
p7_js(measure::WasmTarget.WasmExternRef, value::Float64, unit::WasmTarget.WasmExternRef) =
    p7(WasmTarget.from_js_string(measure), value, WasmTarget.from_js_string(unit))

# each probe: its name, function, argument types and arguments, and the entry compiled for it
# when it is not the function itself (`js`); a probe with `gap = true` is known not to
# compile yet: it is compiled and reported, but does not fail the run
const PROBES = [
    (name = "p1", f = p1, js = nothing, types = (Float64, Float64, Float64, Float64, Float64),
     args = (30.0, 10.0, 1.050, 60.0, 20.0), gap = false),
    (name = "p2", f = p2, js = nothing, types = (Float64,), args = (4.5,), gap = false),
    (name = "p3", f = p3, js = p3_js, types = (String,),
     args = (sprint(io -> writejson(io, build_quiver(4.5))),), gap = false),
    (name = "p4", f = p4, js = nothing, types = (Float64,), args = (1.1,), gap = false),
    (name = "p5", f = p5, js = nothing, types = (Float64,), args = (480.0,), gap = false),
    (name = "p6", f = p6, js = nothing, types = (Float64,), args = (1.052,), gap = false),
    (name = "p7", f = p7, js = p7_js, types = (String, Float64, String),
     args = ("gravity", 12.5, "plato"), gap = false),
    (name = "p8", f = p8, js = nothing, types = (Float64,), args = (4.5,), gap = false),
    (name = "p9", f = p9, js = p9_js, types = (String,),
     args = (sprint(io -> writejson(io, build_quiver(4.5))),), gap = false),
    (name = "p10", f = p10, js = p10_js, types = (String,),
     args = (sprint(io -> writejson(io, build_quiver(4.5))),), gap = false),
    (name = "p11", f = p11, js = nothing, types = (Float64,), args = (4.0,), gap = false),
    (name = "p12", f = p12, js = nothing, types = (Float64,), args = (4.0,), gap = false),
    (name = "p13", f = p13, js = nothing, types = (Float64,), args = (4.5,), gap = false),
    (name = "p14", f = p14, js = p14_js, types = (String,),
     args = [(t,) for t in RECIPE_TEXTS], gap = false),
    (name = "p15", f = p15, js = p15_js, types = (String,),
     args = [(t,) for t in RECIPE_TEXTS], gap = false),
    (name = "p16", f = p16, js = p16_js, types = (String,),
     args = [(t,) for t in RECIPE_TEXTS], gap = false),
    (name = "p17", f = p17, js = p17_js, types = (String, String),
     args = [(LIBRARY_JSON, t) for t in RECIPE_TEXTS], gap = false),
]
