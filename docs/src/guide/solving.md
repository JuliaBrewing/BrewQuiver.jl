# Targets and solving

```@setup solve
using BrewQuiver; include(joinpath(pkgdir(BrewQuiver), "docs", "quivers.jl"))
q = single_batch()
```

[`solve!`](@ref) changes parameters of a quiver so that its brew meets targets, by
Newton's method on its brews.

## Targets

A target is `node => f => goal`, for any function `f` of the contents of the node
(`gravity`, `original_gravity`, `volume`, `ibu`, `srm`, `abv`, `carbonation`, ...), with
the goal in any unit of its dimension or of an equivalent one: specific gravity, °P and
Brix (converted with the gravity model of the brew), carbonation in volumes or in grams per
litre, concentrations in mg/L or in ppm. The value reached is given in the unit of the goal.

A graphical application gives a target by names: the name of the measure and the value and
unit of the goal, with the unit names of BeerJSON (`"sg"`, `"plato"`, `"brix"`, `"EBC"`,
`"Lovi"`, `"SRM"`, `"l"`, `"gal"`, `"vols"`, `"g/l"`, ..., or `""` for a plain number).
As in BeerJSON, the unit name `"vols"` is a carbonation, volumes of CO₂, which is
UnitfulBrewing's `volsCO2`:

```@example solve
Target(:fermentor, "gravity", 12.5, "plato")
```

The measures by name are `volume`, `gravity`, `original_gravity`, `carbonation`, `abv`,
`abw`, `ibu`, `srm`, `mcu`, `real_extract`, `apparent_attenuation`, `temperature`,
`total_mass`, `grist`, `mash_ph` and `residual_alkalinity`; with the units by name, they are the ones
the WebAssembly build knows. Any other function of contents, and any other unit, works
natively, e.g. a ratio of bitterness to gravity:

```julia
bugu(c) = ustrip(u"IBU", ibu(c)) / (1000 * (ustrip(u"sg", gravity(c)) - 1))
solve!(q, :wort => bugu => 0.6; vary = Amount(:goldings))
```

## What varies

- [`Amount`](@ref)`(lots...)` scales the amounts of lots together, keeping their
  proportions (a grain bill), with the transfers of masses and volumes leaving them.
- [`Setting`](@ref)`(source => destination, field)` varies a numeric field of an arrow:
  the `amount` of a transfer (a blend fraction), the `time` of a boil, the `stand` of a
  hop stand, the `temperature` of a mash rest, ...

There are as many parameters as targets.

## Example

The grain bill, hops, sparge water and priming sugar for an original gravity, a bitterness,
a pre-boil volume and a carbonation:

```@example solve
sol = solve!(q, :fermentor => gravity => 1.052u"sg", :wort => ibu => 35u"IBU",
             :kettle => volume => 28u"L", :bottles => carbonation => 2.4u"volsCO2";
             vary = [Amount(:pale, :crystal), Amount(:goldings), Amount(:sparge_water),
                     Amount(:priming_sugar)])
```

The quiver is changed in place:

```@example solve
q[:pale].initial
```

A goal in other units:

```@example solve
solve!(q, :fermentor => gravity => 13u"°P"; vary = [Amount(:pale, :crystal)])
q[:pale].initial
```

The [`Solution`](@ref) holds whether it converged, the iterations, the values of the
parameters (the factor of an `Amount` on its lots as they were, the field of a `Setting`),
the values reached, in the units of the goals, and the lots scaled by the amounts
(`sol.lots[:pale]`). If the targets cannot be met (e.g. a bitterness beyond what a hop
stand gives), the solver stops and says so in `sol.converged`, leaving the quiver at the
closest point it reached.

The blend fractions of a parti-gyle are solved the same way; see [A parti-gyle](@ref).
