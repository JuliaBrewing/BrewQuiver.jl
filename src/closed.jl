# The closed sets of types: calls on a value of an abstract type (an arrow, a solid, ...)
# that test its type against the types BrewQuiver defines, by a chain of `isa`, rather than
# leaving the choice of the method to dynamic dispatch. Each branch calls `f` on a concrete
# type, so the call resolves when the code is compiled, as the WebAssembly build needs (see
# "WebAssembly" in CONTRIBUTING.md). A new subtype must be added here, and to the probes in
# `wasm/probes.jl`.
#
# Natively, the other subtypes (those defined by users, e.g. a new transformation) go to
# dynamic dispatch, in `_on_other`; the WebAssembly build replaces that function with an
# error (ext/BrewQuiverWasmTargetExt.jl).

_on_other(f, x) = f(x)

# an `ArgumentError`, natively; `message()` gives its text (which prints values, as the
# WebAssembly build can't: there, the error has no text)
_fail(message) = throw(ArgumentError(message()))

# a warning, natively (logging is not in the WebAssembly build); `message()` gives its text
_warn(message) = (@warn message(); nothing)

# a note, natively, for what a reader leaves out; `message()` gives its text
_info(message) = (@info message(); nothing)

#     _on_arrow(f, a::AbstractArrow)
#
# `f(a)`, resolved over the arrows of BrewQuiver.
@inline function _on_arrow(f, a::AbstractArrow)
    a isa Transfer && return f(a)
    a isa Drain && return f(a)
    a isa AbstractTransformation && return _on_transformation(f, a)
    return _on_other(f, a)
end

#     _on_transformation(f, t::AbstractTransformation)
#
# `f(t)`, resolved over the transformations of BrewQuiver.
@inline function _on_transformation(f, t::AbstractTransformation)
    t isa MashRest && return f(t)
    t isa Boil && return f(t)
    t isa Chill && return f(t)
    t isa Ferment && return f(t)
    t isa Prime{CornSugar} && return f(t)
    t isa Prime{Sucrose} && return f(t)
    t isa Prime{Glucose} && return f(t)
    t isa Prime{PrimingSugar} && return f(t)
    t isa Carbonate && return f(t)
    return _on_other(f, t)
end

#     _on_solid(f, s::AbstractSolid)
#
# `f(s)`, resolved over the solids of BrewQuiver: the additions of fermentables, hops and
# cultures, by mass or by count, and the residues.
@inline function _on_solid(f, s::AbstractSolid)
    s isa Addition{Fermentable, KgQ} && return f(s)
    s isa Addition{Hop, KgQ} && return f(s)
    s isa Addition{Culture, KgQ} && return f(s)
    s isa Addition{Culture, Float64} && return f(s)
    s isa Addition{Fermentable, Float64} && return f(s)
    s isa Addition{Hop, Float64} && return f(s)
    s isa Residue && return f(s)
    s isa HopMatter && return f(s)
    s isa YeastCake && return f(s)
    return _on_other(f, s)
end

#     _on_ingredient(f, i::AbstractIngredient)
#
# `f(i)`, resolved over the ingredients of BrewQuiver.
@inline function _on_ingredient(f, i::AbstractIngredient)
    i isa Fermentable && return f(i)
    i isa Hop && return f(i)
    i isa Culture && return f(i)
    i isa Salt{Gypsum} && return f(i)
    i isa Salt{CalciumChloride} && return f(i)
    i isa Salt{EpsomSalt} && return f(i)
    i isa Salt{MagnesiumChloride} && return f(i)
    i isa Salt{TableSalt} && return f(i)
    i isa Salt{BakingSoda} && return f(i)
    i isa Salt{Chalk} && return f(i)
    i isa Salt{SlakedLime} && return f(i)
    i isa Acid{LacticAcid} && return f(i)
    i isa Acid{PhosphoricAcid} && return f(i)
    return _on_other(f, i)
end

#     GravityModel
#
# the equivalences between sugar content and specific gravity, `SugarGravityEquivalence` of
# UnitfulBrewing, under the name this package uses for a kind of model. A new equivalence
# defined elsewhere is one of them, and is resolved by `_on_other` (natively).
const GravityModel = SugarGravityEquivalence

#     _on_gravity(f, eq::GravityModel)
#
# `f(eq)`, resolved over the equivalences between sugar content and specific gravity.
@inline function _on_gravity(f, eq::GravityModel)
    eq isa SugarGravityQuad && return f(eq)
    eq isa SugarGravity && return f(eq)
    return _on_other(f, eq)
end

#     _on_bitterness(f, m::BitternessModel)
#
# `f(m)`, resolved over the models of bitterness of BrewingFormulas.
@inline function _on_bitterness(f, m::BitternessModel)
    m isa Tinseth && return f(m)
    m isa Rager && return f(m)
    return _on_other(f, m)
end

#     _on_color(f, m::ColorModel)
#
# `f(m)`, resolved over the models of colour of BrewingFormulas.
@inline function _on_color(f, m::ColorModel)
    m isa Morey && return f(m)
    m isa Daniels && return f(m)
    m isa Mosher && return f(m)
    m isa DrueyDaniels && return f(m)
    m isa DrueyNoonan && return f(m)
    return _on_other(f, m)
end

#     _on_abv(f, m::ABVModel)
#
# `f(m)`, resolved over the models of alcohol by volume of BrewingFormulas.
@inline function _on_abv(f, m::ABVModel)
    m isa Balling && return f(m)
    m isa SimpleABV && return f(m)
    return _on_other(f, m)
end

#     _on_refractometer(f, m::RefractometerModel)
#
# `f(m)`, resolved over the models of refractometer readings of BrewingFormulas.
@inline function _on_refractometer(f, m::RefractometerModel)
    m isa TerrillCubic && return f(m)
    m isa TerrillLinear && return f(m)
    return _on_other(f, m)
end

#     _on_timing(f, t::Union{Nothing, AbstractTiming})
#
# `f(t)`, resolved over the timings of BrewQuiver (and `nothing`).
@inline function _on_timing(f, t::Union{Nothing, AbstractTiming})
    t === nothing && return f(t)
    t isa Remaining && return f(t)
    t isa At && return f(t)
    return _on_other(f, t)
end
