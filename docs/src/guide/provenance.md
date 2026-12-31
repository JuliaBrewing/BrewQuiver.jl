# Provenance and export

```@setup prov
using BeerJSON
using BrewQuiver; include(joinpath(pkgdir(BrewQuiver), "docs", "quivers.jl"))
q = single_batch()
res = brew(q)
```

## Shares and attribution

[`shares`](@ref)`(res, q, product)` gives the share of each lot (ingredient or water) used
for a product:

```@example prov
shares(res, q, :bottles)
```

In a single batch everything goes to the one product, so all the shares are 1; in a
parti-gyle they split (see [A parti-gyle](@ref)).

[`attribution`](@ref)`(res, q, product)` gives the share of every node: the fraction of
its contents that goes into making the product, following the liquid, with what is left
behind (spent grain, trub, yeast cake) allocated to the products it serves.

```@example prov
attribution(res, q, :bottles)
```

In a parti-gyle, the shares of each lot among the beers add up to what was used of it,
which is how a quiver turns into one recipe per beer.

## Contributions

A share says how much of a lot was used; a contribution says what that part of it gave.
They are different things: a lot can be used whole and still give only part of the extract,
and two lots used alike can give very different colour — a kilogram of crystal malt gives
little extract and a lot of colour, a hop gives bitterness and nothing else.

[`contributions`](@ref)`(res, q, product)` gives a [`Contribution`](@ref) per lot: the
extract it gives the product's liquid, the colour units (lb × °L, as [`Liquid`](@ref) holds
them) and the iso-alpha acids, each with its share of the product's total.

```@example prov
[(c.lot, round(100c.extract_share; digits = 1), round(100c.color_share; digits = 1),
  round(100c.isoalpha_share; digits = 1)) for c in contributions(res, q, :bottles)]
```

The extract is counted before fermentation, which turns extract into alcohol without
changing which lot it came from: it is what the original gravity of the product is made of.
What a lot releases into a liquid — the extract and the colour a fermentable gives when it
dissolves, the iso-alpha acids a hop gives in a boil, what the liquid of the lot itself
holds — is followed from the node where it was released to the product, with the fraction of
the liquid that each arrow moves. Unlike the share of [`attribution`](@ref), that fraction
is what actually reaches the product: what a node leaves behind reaches nothing.

So the contributions are exact, and add up to what the brew computes for the product:

```@example prov
cs = contributions(res, q, :bottles)
l = liquid(res[:bottles])
(sum(c -> c.extract, cs), l.extract + 2.0665 * l.alcohol,
 sum(c -> c.color, cs), l.color, sum(c -> c.isoalpha, cs), l.isoalpha)
```

The bitterness of the product in IBU is then the sum of the IBU each lot gives. A lot that
gives nothing of a measure — a hop of extract, a malt of iso-alpha acids, a dry hop of
bitterness — gives 0, and so does a lot that does not reach the product.

## BeerJSON recipes

BeerJSON recipes are linear, so a quiver is exported as **one recipe per product**,
holding the shares of its lots: [`recipe`](@ref)`(res, q, product)`, [`recipes`](@ref)`(res,
q)` for all the products, and `writejson(path, res, q)` for a BeerJSON document.
[`tojson`](@ref)`(res, q)` gives the text of that document instead of writing it, for an
interface that saves the file itself.

```@example prov
r = recipe(res, q, :bottles; name = "Bitter", author = "BrewQuiver")
(r.name, quantity(r.batch_size), quantity(r.original_gravity))
```

```@example prov
path = writejson(tempname() * ".json", res, q; author = "BrewQuiver")
length(readjson(BeerJSONParser, path).beerjson.recipes)
```

```@example prov
first(split(tojson(res, q; author = "BrewQuiver"), "\n"), 3)
```

The recipe has the mash steps, the boil (with its hop stand), the fermentation steps, the
additions with their timing, the water and the efficiency of the brew
([`brewhouse_efficiency`](@ref)). A recipe exported from a quiver and imported back (with
the equipment of its kettle) brews to the same wort and beer.

Its `author` and its `created` date are the brew's own ([`brewauthor`](@ref) and
[`brewdate`](@ref)) unless they are given, as above; its name is the product's, so that the
recipes of several products are told apart, so pass `name = brewname(q)` for the brew's own
name.
