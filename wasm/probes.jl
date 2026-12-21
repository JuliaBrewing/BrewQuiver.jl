# The probes of the WebAssembly build: small entry points with scalar or String arguments
# and a Float64 result, compiled with WasmTarget.jl and compared with native Julia. See
# README.md.

using Unitful, UnitfulBrewing, BrewingFormulas, BrewQuiver, WasmTarget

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
    return q
end

# the original gravity, in sg, of the chilled wort of a brew
og_chilled(q::Quiver) = ustrip(u"sg", original_gravity(brew(q)[:chilled]))

# the original gravity of the chilled wort of the single batch, built and brewed
p2(pale_kg::Float64) = og_chilled(build_quiver(pale_kg))

# the same, read from a file of quivers
p3(json::String) = og_chilled(readjson(Quiver, IOBuffer(json)))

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

# the entries compiled for probes with String arguments: JavaScript passes a string as a host
# reference, which WasmTarget converts to a String
p3_js(json::WasmTarget.WasmExternRef) = p3(WasmTarget.from_js_string(json))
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
]
