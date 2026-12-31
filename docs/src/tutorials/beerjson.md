# A BeerJSON recipe

[BeerJSON](https://beerjson.github.io/beerjson/) is the JSON format for brewing recipes,
read and written in Julia by [BeerJSON.jl](https://github.com/JuliaBrewing/BeerJSON.jl).
A BeerJSON recipe builds its quiver: its ingredients as lots, the water, and the stages of
the mash tun, the kettle, the fermentor and the packaging.

## Reading a recipe

We take the RR Summer Bitter from the samples of BeerJSON.jl:

```@example bj
using Unitful, UnitfulBrewing, BrewingFormulas, BeerJSON, BrewQuiver

file = joinpath(pkgdir(BeerJSON), "test", "samples", "converted", "RRSummerBitter.json")
recipe = only(readjson(BeerJSONParser, file).beerjson.recipes)
recipe.name
```

## Its quiver

```@example bj
q = Quiver(recipe; calibration = BrewhouseEfficiency())
```

The quiver is named after the recipe, and carries its author and its `created` date as the
brew's own ([`brewname`](@ref), [`brewauthor`](@ref), [`brewdate`](@ref)):

```@example bj
(brewname(q), brewauthor(q), brewdate(q))
```

Each ingredient became a lot, with an arrow per addition, timed as in the recipe; the mash
steps became mash rests (and infusions, decoctions), the boil a [`Boil`](@ref), the
fermentation steps [`Ferment`](@ref)s. The ingredient records convert to the working types
with `Fermentable(addition)`, `Hop(addition)` and `Culture(addition)`.

The volumes a recipe does not give are solved for its own targets: the **sparge water**
for its pre-boil volume, the **evaporation rate** and the **kettle loss** for its batch size:

```@example bj
volume(q[:sparge_water_1].initial)
```

An `equipment` (a BeerJSON `EquipmentType`, given as `Quiver(recipe; equipment = ...)` or
taken from the document) gives the grain absorption, the dead spaces, the losses and the
boil rate, as [`Vessel`](@ref)s of the quiver.

## Calibration

A recipe states the brewhouse efficiency of the brewery it was written for. With
[`BrewhouseEfficiency`](@ref), the conversion of the mash is adjusted so that the quiver
reproduces it; with [`NoCalibration`](@ref) (the default), the efficiency follows from the
processes of the quiver:

```@example bj
res = brew(q)
(brewhouse_efficiency(res, q), quantity(recipe.efficiency.brewhouse))
```

```@example bj
q0 = Quiver(recipe)
brewhouse_efficiency(brew(q0), q0)
```

## The beer

```@example bj
beer = res[:beer]
(og = original_gravity(beer), fg = gravity(beer), abv = abv(beer), ibu = ibu(beer), color = srm(beer))
```

When a recipe states its own estimates (`original_gravity`, `ibu_estimate`,
`color_estimate`), they may differ from these: the recipe's software may use other
formulas for the hop utilization or the color, and its losses are not always stated.
Choose the models with `brew(q; models = ...)`.

## Mash temperatures

The mash steps become rests, and [`rest_temperatures`](@ref) shows, for each one, the
temperature its mash reaches by mixing alone (the heat balance of the water, the grain and
what was added) next to the temperature of the rest:

```@example bj
rest_temperatures(res, q)
```

A decoction mash makes it clearer. Here the recipe is given three steps instead: a protein
rest, then two decoctions, each of the fraction of the mash that reaches the next step:

```@example bj
step(name, type, T, t; kw...) = BeerJSON.MashStepType{Int64, Float64}(; name, type,
    step_temperature = (unit = "C", value = T), step_time = (unit = "min", value = t), kw...)
decocted = BeerJSON.setfields(recipe; mash = BeerJSON.setfields(recipe.mash; mash_steps = [
    step("Protein rest", "infusion", 50, 20),
    step("Saccharification", "decoction", 66, 60),
    step("Mash out", "decoction", 76, 10)]))
qd = Quiver(decocted)
rest_temperatures(brew(qd), qd)
```

Each decoction is boiled in the kettle (`:decoction_2`, `:decoction_3`) and returned to the
mash (`:mash_2_in`, `:mash_3_in`). It brings the mash almost to its rest: the water it
evaporates takes some heat away. The strike water of the recipe has no infusion
temperature, so the importer gives it the strike temperature (`strike_temperature`) that
brings the grain, at the grain temperature of the recipe, to the first step: the dough-in
reaches the protein rest exactly.

## What the importer reads

- Fermentable, hop, culture and miscellaneous additions, with their timing (mash, boil,
  first wort, whirlpool, dry hop, priming).
- The water additions, as the [`WaterProfile`](@ref) of the water, and the "water agent"
  additions (gypsum, calcium chloride, lactic acid, ...) as [`Salt`](@ref)s and
  [`Acid`](@ref)s; the distilled water pH of fermentable records.
- The mash steps: infusions (the water that reaches their temperature, when they give no
  amount), temperature steps and decoctions (their boil and return); the grain temperature,
  and the strike temperature of the strike water when the first step gives none.
- The boil steps, a whirlpool as a hop stand, the chilling.
- The fermentation steps, and priming as a priming sugar.

Where a recipe is incomplete (a culture without attenuation, a dry hop without time), the
importer warns and takes a default. A [`Library`](@ref) can complete it: `Quiver(recipe;
library = lib)` (see [Ingredient library](../guide/library.md)).

## From the text of a document

A document can be read from its text, with no file system:

```@example bj
text = read(file, String)
r = only(BeerJSON.fromjsontext(BeerJSONParser, text).beerjson.recipes)
length(nodes(Quiver(r)))
```

That path — the text of the document, the recipe, its quiver and its brew — compiles to
WebAssembly, so a web version imports a recipe in the browser from the file the user picks,
with the same results as here. An ingredient `library` is the exception: it is read
natively only (see "WebAssembly" in
[CONTRIBUTING.md](https://github.com/JuliaBrewing/BrewQuiver.jl/blob/main/CONTRIBUTING.md)).

## And back

A quiver exports as BeerJSON recipes, one per product (see [Provenance and
export](@ref)). A recipe exported from a quiver and imported back, with the equipment of
its kettle, brews to the same wort and beer.
