# Extending BrewQuiver

```@setup ext
using BrewQuiver; include(joinpath(pkgdir(BrewQuiver), "docs", "quivers.jl"))
```

## A new transformation

A transformation is a subtype of [`AbstractTransformation`](@ref) that implements
[`transform`](@ref)`(t, contents, models) -> (contents, released)`: the contents after it,
and what it released from the quiver, as a NamedTuple `(water, co2)` of masses (negative
for what it took in). With a `time` field, its [`duration`](@ref) is that time; otherwise
it implements `duration`. A transformation that sets a temperature does it with
[`with_temperature`](@ref); the heat it exchanges with the environment is computed by
[`brew`](@ref), from the [`heat`](@ref) of the contents before and after it.

A cold crash, which only cools the beer:

```@example ext
struct ColdCrash <: BrewQuiver.AbstractTransformation
    temperature::typeof(1.0u"°C")
    time::typeof(1.0u"d")
end
ColdCrash(; temperature = 2u"°C", time = 2u"d") = ColdCrash(temperature, time)

BrewQuiver.transform(t::ColdCrash, c::Contents, models) =
    (with_temperature(c, t.temperature), (water = 0.0u"kg", co2 = 0.0u"kg"))

q = single_batch()
add!(q, :crashed; vessel = :fermentor)
disconnect!(q, :beer => :bottling)
connect!(q, :beer => :crashed, ColdCrash())
connect!(q, :crashed => :bottling, Drain())
res = brew(q)
(temperature(res[:crashed]), only(res[:beer => :crashed]).released.heat)
```

The transformation should conserve mass: what it changes in the contents is either
released (`water`, `co2`) or moved within them (extract to alcohol, ...). The heat is
conserved by construction: what the transformation changes is recorded as exchanged with
the environment. To move masses without changing the temperature, keep the heat of the
contents, e.g. `Contents(new_liquid, solids, heat(c) - heat(new_liquid))`. The tests of
BrewQuiver check the balance of the whole quiver with `leftovers` and `released`; do the
same for a new arrow.

The formulas a transformation needs belong in
[BrewingFormulas.jl](https://github.com/JuliaBrewing/BrewingFormulas.jl), with their
references.

The arrows defined outside BrewQuiver, like this one, work natively, not in the WebAssembly
build of BrewQuiver, which compiles only the arrows it knows (see "WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md)).

## Saving it

The files of quivers write the arrows they know. A new type is registered with
[`BrewQuiver.register_json_type`](@ref): its values are then written as objects of their
fields, and rebuilt with its constructor of all the fields, in order.

```@example ext
BrewQuiver.register_json_type(ColdCrash)
path = writejson(tempname() * ".json", q)
readjson(Quiver, path)[:crashed => :bottling]
```

## Models

The models of a brew are those of BrewingFormulas (`brew(q; models = (bitterness =
Rager(),))`), held in a [`Models`](@ref). A new model is a new subtype there, with its
methods, `BrewingFormulas.model_name` among them: that is the name a file of quivers and a
BeerJSON export record. The quiver uses the model as soon as it is passed to `brew`. A new
equivalence between sugar content and specific gravity is a subtype of
`UnitfulBrewing.SugarGravityEquivalence`, with its two `edconvert` methods. For the
WebAssembly build a new model is also added to the closed set of its kind (see "WebAssembly"
in CONTRIBUTING.md), since a model is resolved where it is used.

## Timings and solids

New timings ([`AbstractTiming`](@ref)) and solids ([`AbstractSolid`](@ref)) are possible,
but touch the internals of the arrows (how they mix, split and dissolve); open an issue
first.
