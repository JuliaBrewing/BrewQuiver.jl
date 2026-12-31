# API reference

```@meta
CurrentModule = BrewQuiver
```

```@docs
BrewQuiver
```

```@contents
Pages = ["api.md"]
Depth = 2:2
```

## Liquids

```@docs
Liquid
water
wort
mass
volume
gravity
original_gravity
carbonation
with_temperature
temperature
heat
heat_capacity
REFERENCE_TEMPERATURE
```

## Water chemistry

```@docs
Minerals
WaterProfile
profile
residual_alkalinity(::Liquid)
mash_ph(::Contents)
```

## Ingredients

```@docs
AbstractIngredient
Fermentable
Hop
Culture
Salt
Acid
HOP_FORM_FACTORS
```

## Contents and solids

```@docs
Contents
liquid
total_mass
grist
AbstractSolid
Addition
Residue
HopMatter
YeastCake
AbstractTiming
Remaining
At
```

## Arrows

```@docs
AbstractArrow
AbstractTransformation
transform
Transfer
Drain
MashRest
Boil
Chill
Ferment
Prime
Carbonate
priming_mass
```

## Quivers

```@docs
Quiver
Node
add!
connect!
disconnect!
remove!
rename!
Base.setindex!(::Quiver, ::Any, ::Symbol)
Base.setindex!(::Quiver, ::AbstractArrow, ::Pair{Symbol, Symbol})
Base.getindex(::Quiver, ::Pair{Symbol, Symbol}, ::Integer)
Base.setindex!(::Quiver, ::AbstractArrow, ::Pair{Symbol, Symbol}, ::Integer)
nodes
arrows
vessel
vessel!
vessels
predecessors
descendants
nodeview
brewname
brewauthor
brewdate
```

## Equipment

```@docs
Vessel
equip!
unequip!
equipment
overfilled
```

## Brewing

```@docs
brew
rebrew!
Models
BrewResult
NodeResult
ArrowResult
leftover
leftovers
released
products
rest_temperatures
```

## Timeline

```@docs
duration
timeline
Timeline
Interval
makespan
overlaps
vesselchart
```

## Targets and solving

```@docs
solve!
AbstractParameter
Amount
Setting
Target
Solution
```

## Provenance

```@docs
attribution
shares
contributions
Contribution
```

## BeerJSON

```@docs
AbstractCalibration
NoCalibration
BrewhouseEfficiency
brewhouse_efficiency
recipe
recipes
```

## Files

```@docs
writejson
tojson
readjson
register_json_type
write_beerjson
```

## Ingredient library

```@docs
Library
stock
lookup
requirements
shortages
consume!
```

## Index

```@index
Pages = ["api.md"]
```
