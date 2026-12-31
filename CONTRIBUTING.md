# Contributing to BrewQuiver

- Quantities in the API are Unitful quantities; docstrings are prose, with an example where
  it helps.
- Tests go in `test/runtests.jl` (and `test/beerjson.jl` for BeerJSON). Run them with
  `julia --project -e 'using Pkg; Pkg.test()'`.
- A change of behaviour is documented in `README.md` and in `docs/src`.
- Brewing formulas belong in [BrewingFormulas.jl](https://github.com/JuliaBrewing/BrewingFormulas.jl),
  with the sources they come from. Numbers are never guessed: each one has a reference.

## WebAssembly

The brewing path of BrewQuiver (building a quiver, including `Quiver(recipe)` for a BeerJSON
recipe, `brew`, `rebrew!`, `timeline`, `solve!`, and reading and writing a file of quivers
with `readjson` and `writejson`) compiles to WebAssembly with
[WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl), so that a web version can
run the engine in the browser. The probes in `wasm/` (see `wasm/README.md`) compile entry
points of that path, run them in Node and compare them with native Julia. CI runs them, and
fails when a probe no longer compiles or its result differs from native.

The import of a BeerJSON recipe is on that path from the text of the document: BeerJSON.jl
reads it with `fromjsontext` and `Quiver(r::BeerJSON.RecipeType; ...)` builds the quiver,
without a file system (the probes `p14` and `p15`), with an ingredient library read from
the text of another document (`p17`). A [`Library`](src/library.jl) holds the fermentables,
the hops and the cultures each in a `Dict` of its own, read by a method of its own
(`_library_fermentable`, `_library_hop`, `_library_culture` in `src/beerjson.jl`), and the
stock in a `Stock`, one type for a mass, a volume or a count: a container of values behind
their abstract type, or of `Any`, would be a lookup the build cannot resolve. One thing of
that importer is native only: the quantities of the document are read by the tables of
`src/beerjson.jl` (`_bj_volume`, `_bj_mass`, ... , one function per dimension, each returning
one concrete type), not by `BeerJSON.quantity`, whose Unitful extension holds the units in a
`Dict{String, Any}` keyed by the type of the record. The tables mirror BeerJSON's own
(`BeerJSON.unit_table`), and the tests check them against it. The counts of yeast packs of
an inventory are native only too: BeerJSON has no place for them, so a library writes them
among the extra properties of a culture record, a `Dict{String, Any}` the build cannot read
(`_extra_count` has an overlay in the extension that returns nothing).

The BeerJSON export (`recipe`, `recipes`, `writejson(path, res, q)` and `tojson(res, q)`) is
not on that path, although BeerJSON.jl writes a document in the browser since its 0.0.3: the
recipes are gathered with comprehensions, `Set`s and `Dict`s over values of abstract types,
and the units go through BeerJSON's Unitful extension, which reads a table at run time. A
probe over `tojson(res, q)` is rejected at 167 calls. Exporting a brew from the browser means
rewriting `src/export.jl` to the rules below, and is a change of its own.

WasmTarget compiles a closed world: every call must be resolved when the code is compiled.
What that asks of the code:

- **No call on a value of an abstract type.** A value taken from a `Vector{AbstractArrow}`,
  a `Vector{AbstractSolid}`, a field typed `Union{Nothing, AbstractTiming}`, ... is passed
  to a function through one of the *closed sets* below, which test its type with a chain
  of `isa` and call the function on a concrete type. Calling a function directly with an
  argument of an abstract type is rejected, even when one method matches. Functions with
  closures over such values, and comprehensions over them, are rejected the same way.
- **No `Any`.** No `Dict{String, Any}`, `Dict{Any, ...}`, `Vector{Any}` or untyped
  comprehensions whose element type is not inferred on the compiled path; build vectors
  and dictionaries with their element types (`out = Tuple{Symbol, Int, AbstractArrow}[]`
  and `push!`).
- **No lookup by the type of a value at run time.** A table keyed by types
  (`Dict{DataType, String}`) cannot be read in the WebAssembly build, which cannot decide a
  type test at run time: a value per type is a method per type, written in a loop over the
  table (`_salt_name` in `src/ingredients.jl`, the name of each brewing salt).
- **Concrete return types.** Prefer functions that return one concrete type and dispatch at
  the leaves: a function returning a union of many types is widened by inference to the
  abstract type.
- **An abstract value is not passed to a call either.** Not as an argument and not as a
  keyword: the method the call resolves to is undetermined, so `volume(l; eq)` with an `eq`
  that is a union of two models is rejected exactly as a call on `eq` would be. Resolve the
  model before the call, at the top of the body that uses it, and pass the concrete one down
  (`_boil` and `_ferment` in `src/arrows.jl`, `_pass` in `src/brew.jl`).
- **A captured variable that is then assigned is boxed.** A closure captures a variable by
  reference if the enclosing body assigns it after the capture, and `Core.Box.contents` is
  `Any`, which the build cannot read: give the new value a name of its own (`carbonated` in
  `transform(::Carbonate, ...)`).
- **A choice carried in a value, not in a type.** What the user chooses must not become a type
  parameter of what the code then works on: each choice would compile that code again. The
  models of a brew are the example. They are held in a [`Models`](src/brew.jl), one type
  whatever the models in it, with a field per kind behind its abstract type; so `brew` and
  everything that reads a `BrewResult` is compiled once, and each model is resolved where it
  is used, through the closed sets `_on_gravity`, `_on_bitterness`, `_on_color`, `_on_abv`
  and `_on_refractometer`. A NamedTuple cannot do this: its field types are always the
  concrete types of its values, so a NamedTuple of models is a type per combination of them
  — eighty of them here.
- **No regex, no logging (`@warn`), no `eval` or `invokelatest`** on the compiled path. A
  warning goes through `_warn(() -> message)` (src/closed.jl), which the WebAssembly build
  silences. A message of an error interpolates strings and numbers, not Unitful quantities
  (their `show` reads the environment) nor names of types with Unicode symbols; an error
  whose message prints them goes through `_fail(() -> message)`, which the WebAssembly
  build throws without the message.
- **No closures in generated functions**: a `@generated` body that needs a function of a
  value calls a top-level function, or a callable struct (`_InGoal` in src/solve.jl).
- **Exceptions are caught, not read**: the WebAssembly build catches an error but can't
  read which one it was (`catch e; e isa ArgumentError ...`); such a function gets an
  overlay in the extension that catches any error.
- **Parametric types appear as their instances**: `Prime{CornSugar}`, `Salt{Gypsum}`,
  `Addition{Hop, KgQ}`, ... in the chains of `isa`.

### The closed sets

They are in `src/closed.jl`, one function per abstract type:

| Function | Abstract type | Its subtypes, in the chain |
|:---------|:--------------|:---------------------------|
| `_on_arrow(f, a)` | `AbstractArrow` | `Transfer`, `Drain`, then `_on_transformation` |
| `_on_transformation(f, t)` | `AbstractTransformation` | `MashRest`, `Boil`, `Chill`, `Ferment`, `Prime{S}` for the four priming sugars, `Carbonate` |
| `_on_solid(f, s)` | `AbstractSolid` | `Addition{I, A}` for `Fermentable`, `Hop`, `Culture` by mass and by count, `Residue`, `HopMatter`, `YeastCake` |
| `_on_ingredient(f, i)` | `AbstractIngredient` | `Fermentable`, `Hop`, `Culture`, `Salt{S}` for the eight salts, `Acid{A}` for the two acids |
| `_on_timing(f, t)` | `Union{Nothing, AbstractTiming}` | `nothing`, `Remaining`, `At` |
| `_on_gravity(f, eq)` | `GravityModel` (`UnitfulBrewing.SugarGravityEquivalence`) | `SugarGravityQuad`, `SugarGravity` |
| `_on_bitterness(f, m)` | `BitternessModel` | `Tinseth`, `Rager` |
| `_on_color(f, m)` | `ColorModel` | `Morey`, `Daniels`, `Mosher`, `DrueyDaniels`, `DrueyNoonan` |
| `_on_abv(f, m)` | `ABVModel` | `Balling`, `SimpleABV` |
| `_on_refractometer(f, m)` | `RefractometerModel` | `TerrillCubic`, `TerrillLinear` |

The five over the models of BrewingFormulas are what lets a brew with any models compile: a
model comes out of a [`Models`](src/brew.jl) behind its abstract type, and is resolved
before anything is called with it. Each body that brews does that once, at its top — `_pass`
(`src/brew.jl`), `_boil` and `_ferment` (`src/arrows.jl`), `transform(::Carbonate, ...)`,
and `_computed_json` (`src/files.jl`) for the values a file records — so what it resolves is
the body of one transformation, not the brew: the whole of `brew` is compiled once. `wort`,
`gravity` and `original_gravity` resolve the equivalence themselves, for a caller that has
only the abstract one. A new model of BrewingFormulas is added to its chain here; its name comes from
`BrewingFormulas.model_name`, which has a method per model.

A lot of a brewing salt or of an acid is not among the solids: `Contents(Salt(Gypsum()) =>
4u"g")` dissolves it, holding its ions in the `Minerals` of the liquid (and an acid's
milliequivalents in its alkalinity), so the node is water, and it is `_on_ingredient` that
such a lot goes through, where an interface holds the ingredient and the amount apart. An
amount that is not a mass, or a volume for an acid, is refused, so no addition of a salt or
of an acid can reach the solids and `_on_solid` needs no branch for one.

`src/solve.jl` has three more, for the solver:

| Function | What | The chain |
|:---------|:-----|:----------|
| `_on_measure(f, m)` | the function of a `Target` | `_MEASURES`: `volume`, `gravity`, `original_gravity`, `carbonation`, `abv`, `abw`, `ibu`, `srm`, `mcu`, `real_extract`, `apparent_attenuation`, `temperature`, `total_mass`, `grist`, `mash_ph`, `residual_alkalinity` |
| `_in_goal(v, goal, models, node)` | the unit of the goal of a `Target` | `_TARGET_UNITS` (by their names in BeerJSON) of the dimension of `v` or an equivalent one, generated per type of `v` |
| `_on_parameter(f, p)` | `AbstractParameter` | `Amount`, `Setting` |

and `_on_field(f, a, field)` and `_with_field(a, field, x)`, generated for each type of
arrow, read and set a field by its name, for a `Setting`.

Each one ends in `_on_other(f, x)`, which natively calls `f(x)` by dynamic dispatch, so the
types defined by users (a new transformation, see the guide "Extending BrewQuiver") still
work natively. The extension `ext/BrewQuiverWasmTargetExt.jl`, loaded with WasmTarget,
replaces `_on_other` in the WebAssembly build with an error, inlined so that no call of
the native method remains.

The reader of the files of quivers (`src/files.jl`) has the same sets, by the `"type"` of
the objects: `_read_struct` for `AbstractArrow`, `AbstractTiming` and `AbstractSolid`, and
`_read_prime` for the priming sugars. Their fallback, `_read_registered`, reads the types
registered with `register_json_type` dynamically, natively.

The writer builds a `JSONValue` (`src/json.jl`), the type the reader parses into, which
`json_text` writes as text. `_json_struct`, generated for each type, reads its fields one by
one, each with its own type, and sends those of an abstract type to `_json_arrow`,
`_json_solid` and `_json_timing`, which are the closed sets again; `_json_writer` chooses
between them when the method is generated. Its fallback, for the types registered by users,
is `_tojs`, which builds a tree of `Any` natively. The free data of a node view, whose types
are known only at run time, goes through `@_json_free`, a chain of `isa` written where the
value is read.

### Adding a type

A new arrow (or transformation, solid, ingredient, timing) of BrewQuiver is added:

1. to its chain in `src/closed.jl` (`_on_arrow` or `_on_transformation`, `_on_solid`,
   `_on_ingredient`, `_on_timing`), with each instance of a parametric type;
2. for an arrow, timing or solid: to the reader in `src/files.jl` (its branch in
   `_read_struct`, or in `_read_prime` for a priming sugar), and to the types written field
   by field (`for T in (Transfer, ...)` in the same file, which registers the type and gives
   it a `_json_value`);
3. for an ingredient written to files (fermentables, hops, cultures): to
   `_read_ingredients` and its record reader in `src/files.jl`;
4. to the probes: a quiver in `wasm/probes.jl` that uses it (in `build_quiver` or a new
   probe), checked with `julia --project=wasm wasm/run.jl`.

Its methods (`transform`, `duration`, `solid_mass`, ...) are written as for any type; it
is the calls on abstract values that go through the closed sets.

A measure of targets is added to `_MEASURES` in `src/solve.jl` (and to the docstring of
`Target`), and a unit of their goals to `_TARGET_UNITS`, with its name in BeerJSON (the
tests check the names against BeerJSON's tables); a measure that doesn't compile stays out
of the list and works natively.

### The probes

```bash
julia --project=wasm -e 'using Pkg; Pkg.instantiate()'
julia --project=wasm wasm/run.jl            # all the probes, or name some: p2 p3
```

The probe `session` keeps a quiver and its brew between calls, as a GUI does: it reads
the parti-gyle from its file of quivers, replaces arrows and calls `rebrew!`, comparing
every result with native Julia.

A rejected probe prints the verifier errors that are not cascades of others, with the
full text in `wasm/build/<probe>.rejection.txt`: each names the statement and the
provenance of the abstract type, and a stack trace to the line of BrewQuiver. A probe known
not to compile yet has `gap = true` in `wasm/probes.jl`: it is reported, and does not fail
the run.
