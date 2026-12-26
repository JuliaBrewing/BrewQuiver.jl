# Files of quivers: a quiver as a JSON Graph Format (JGF) document, with its ingredients as
# BeerJSON catalogue records, read and written with `readjson` and `writejson` (the
# functions of BeerJSON.jl, with methods for quivers, brew results and libraries).
#
# The document:
#
#     {"graph": {
#         "type": "brewquiver", "directed": true,
#         "metadata": {"format": "BrewQuiver", "format_version": 3, "brewquiver_version": ...,
#                      "ingredients": {"fermentables": [...], "hop_varieties": [...], "cultures": [...]},
#                      "equipment": {"<vessel>": {...}},
#                      "computed": {"models": {...}, "brewquiver_version": ...}},   (optional)
#         "nodes": {"<label>": {"label": ..., "metadata": {"rank": ..., "vessel": ...,
#                   "initial": {...}, "view": {...}, "computed": {...}}}},   (no "initial": empty)
#         "edges": [{"source": ..., "target": ..., "relation": "<arrow type>",
#                    "metadata": {"arrow": {...}}}]}}
#
# Quantities are {"unit": ..., "value": ...}, as in BeerJSON; the other structs are objects
# of their fields, with their "type". The lots refer to their ingredients by name.

# 2: `Liquid` and `Addition` (version 1 named them `Liquor` and `Portion`, with the field
# `liquor` of the contents; still read)
# 3: the `heat` of liquids and the `solids_heat` of contents (versions 1 and 2 have the
# `temperature` of liquids, and the solids at that temperature; still read)
const FORMAT_VERSION = 3

# the units written, by name (a quantity is written in the unit of its type)
const _UNITS = ("kg" => u"kg", "g" => u"g", "mg" => u"mg", "l" => u"L", "ml" => u"mL",
    "min" => u"minute", "hr" => u"hr", "day" => u"d", "C" => u"°C", "l/kg" => u"L/kg",
    "l/hr" => u"L/hr", "1/hr" => u"hr^-1", "l/min" => u"L/minute", "vols" => u"volsCO2",
    "SRM" => u"SRM", "mg/l" => u"mg/L", "g/ml" => u"g/mL", "sg" => u"sg", "IBU" => u"IBU",
    "%" => u"percent", "kJ" => u"kJ")

function _jsunit(q::Unitful.Quantity)
    u = unit(q)
    for (name, v) in _UNITS
        v == u && return name
    end
    throw(ArgumentError("a quantity in $u cannot be written to a file of quivers"))
end
function _unit(name::AbstractString)
    for (n, v) in _UNITS
        n == name && return v
    end
    throw(ArgumentError("the unit $(repr(name)) is not known in files of quivers"))
end

# the types written as objects with their "type", by name: arrows, timings, solids, liquids,
# vessels, priming sugars; a new arrow type is added with `register_json_type`
const _JSON_TYPES = Dict{String, Any}()

"""
    BrewQuiver.register_json_type(T)

Lets the files of quivers (see `writejson`) write and read the values of the type `T`, e.g.
a new [`AbstractArrow`](@ref): as an object of its fields, with its `"type"`, rebuilt with
its constructor of all its fields in order.
"""
register_json_type(T) = (_JSON_TYPES[string(nameof(T))] = T; T)

for T in (Transfer, Drain, MashRest, Boil, Chill, Ferment, Prime, Carbonate, Remaining, At,
          Residue, HopMatter, YeastCake, Liquid, Minerals, Contents, Vessel,
          Sucrose, Glucose, CornSugar, PrimingSugar)
    register_json_type(T)
end
_JSON_TYPES["Liquor"] = Liquid                           # (version 1 of the format)

# Julia values to JSON values
_tojs(::Nothing) = nothing
_tojs(x::Union{Bool, Real, AbstractString}) = x
_tojs(x::Symbol) = String(x)
_tojs(x::Unitful.Quantity) = Dict{String, Any}("unit" => _jsunit(x), "value" => ustrip(x))
_tojs(x::AbstractVector) = Any[_tojs(v) for v in x]
_tojs(x::AbstractDict) = Dict{String, Any}(String(k) => v for (k, v) in x)
function _tojs(x::T) where {T}
    name = string(nameof(T))
    haskey(_JSON_TYPES, name) || throw(ArgumentError(
        "$(nameof(T)) cannot be written to a file of quivers: register it with " *
        "`BrewQuiver.register_json_type`"))
    d = Dict{String, Any}("type" => name)
    for f in fieldnames(T)
        v = getfield(x, f)
        v === nothing || (d[String(f)] = _tojs(v))
    end
    return d
end
# the portions refer to their ingredient by name
_tojs(p::Addition) = Dict{String, Any}("type" => "Addition", "ingredient" => p.ingredient.name,
                                      "amount" => _tojs(p.amount), "timing" => _tojs(p.timing))

# JSON values (as JSON.jl parses them) to Julia values of the type `T`, with the ingredients by
# name: the reader of the types registered by users (see `_read` for the others)
function _fromjs(T, v, ingredients)
    v === nothing && return nothing
    if v isa AbstractDict && haskey(v, "unit")
        return _fit(T, v["value"] * _unit(v["unit"]))
    elseif v isa AbstractDict && get(v, "type", nothing) in ("Addition", "Portion")
        i = get(ingredients, v["ingredient"], nothing)
        i === nothing && throw(ArgumentError("the ingredient $(repr(v["ingredient"])) is not in the file"))
        amount = _fromjs(Union{KgQ, Float64}, v["amount"], ingredients)
        return Addition(i, amount, _fromjs(Union{Nothing, AbstractTiming}, get(v, "timing", nothing), ingredients))
    elseif v isa AbstractDict && haskey(v, "type")
        S = get(_JSON_TYPES, v["type"], nothing)
        S === nothing && throw(ArgumentError("the type $(repr(v["type"])) is not known in files " *
                                             "of quivers: register it with `BrewQuiver.register_json_type`"))
        return _fromfields(S, v, ingredients)
    elseif v isa AbstractVector
        E = T isa Type && T <: AbstractVector ? eltype(T) : Any
        return E[_fromjs(E, x, ingredients) for x in v]
    elseif T isa Type && Symbol <: T && v isa AbstractString
        return Symbol(v)
    elseif v isa Real && !(v isa Bool) && T isa Type && Float64 <: T
        return float(v)
    end
    return v
end
# a quantity in the unit of the quantity type `T` (or of the member of a union of its dimension)
function _fit(T, q)
    T isa Type || return q
    for U in Base.uniontypes(T)
        U <: Unitful.Quantity && isconcretetype(U) && dimension(U) == dimension(q) &&
            return convert(U, uconvert(unit(U), q))
    end
    return q
end

# an object of the type `S`, from its fields
_fromfields(S, v, ingredients) = _fromfields_of(S, v, ingredients)
function _fromfields_of(S, v, ingredients)
    vals = [_fromjs(fieldtype(S, f), _field(v, f), ingredients) for f in fieldnames(S)]
    return S(vals...)
end

# the amount of a transfer, split by its kind, for the constructor
function _read_fields(::Type{Transfer}, v::JSONValue, ingredients)
    amount = _read(fieldtype(Transfer, :amount), _field(v, "amount"), ingredients)
    timing = _read(fieldtype(Transfer, :timing), _field(v, "timing"), ingredients)
    duration = _read(fieldtype(Transfer, :duration), _field(v, "duration"), ingredients)
    amount === nothing && return Transfer(nothing, timing, duration)
    amount isa Float64 && return Transfer(amount, timing, duration)
    amount isa LQ && return Transfer(amount, timing, duration)
    return Transfer(amount::KgQ, timing, duration)
end

# versions 1 and 2 of the format: liquids with a `temperature`, and contents without the heat
# of their solids, which were at the temperature of their liquid
function _fromfields(::Type{Liquid}, v, ingredients)
    haskey(v, "heat") && return _fromfields_of(Liquid, v, ingredients)
    l = _fromfields_of(Liquid, merge(v, Dict("heat" => _tojs(0.0u"kJ"))), ingredients)
    t = get(v, "temperature", nothing)
    return t === nothing ? l : with_temperature(l, _fromjs(CQ, t, ingredients))
end
function _fromfields(::Type{Contents}, v, ingredients)
    haskey(v, "solids_heat") && return _fromfields_of(Contents, v, ingredients)
    return Contents(_fromjs(Liquid, _field(v, :liquid), ingredients),
                    _fromjs(Vector{AbstractSolid}, _field(v, :solids), ingredients))
end

# a field of an object, or its name in version 1 of the format
_field(v, f::Symbol) = get(v, String(f), f === :liquid ? get(v, "liquor", nothing) : nothing)

# The typed reader: JSON values (`JSONValue`) to Julia values of the type `T`, with the
# ingredients by name, resolved for the types of BrewQuiver (see "WebAssembly" in
# CONTRIBUTING.md); the types registered by users go to `_fromjs`, natively.

const _Ingredients = Dict{String, AbstractIngredient}

function _read(::Type{T}, v::JSONValue, ingredients::_Ingredients) where {T}
    if Nothing <: T
        _is_null(v) && return nothing
        return _read_some(Base.nonnothingtype(T), v, ingredients)
    end
    return _read_some(T, v, ingredients)
end

_read_some(::Type{String}, v::JSONValue, ingredients) = _string(v)
_read_some(::Type{Float64}, v::JSONValue, ingredients) = _float(v)
_read_some(::Type{Symbol}, v::JSONValue, ingredients) = Symbol(_string(v))
_read_some(::Type{Vector{E}}, v::JSONValue, ingredients) where {E} =
    E[_read(E, x, ingredients) for x in _elements(v)]

# quantities, and unions of quantities and numbers
function _read_some(::Type{T}, v::JSONValue, ingredients) where {T}
    if Float64 <: T && (v.kind == _FLOAT || v.kind == _INT)
        return _float(v)
    elseif _isobject(v) && _haskey(v, "unit")
        name, x = _string(_get(v, "unit")), _get(v, "value")
        x.kind == _INT && return _quantity(T, x.int, name)
        return _quantity(T, _float(x), name)
    end
    return _read_struct(T, v, ingredients)
end

# the quantity `x` in the unit `name` of the file, as a quantity of `T` (or of the member
# of the union `T` of its dimension), as `_fit` gives it
@generated function _quantity(::Type{T}, x::Real, name::String) where {T}
    branches = Expr[]
    for (n, u) in _UNITS
        U = _fitting(T, typeof(1.0u))
        U === nothing && continue
        push!(branches, :(name == $n && return convert($U, uconvert($(unit(U)), x * $u))))
    end
    return quote
        $(branches...)
        throw(ArgumentError("the unit \"" * name * "\" is not the unit of a quantity there " *
                            "in files of quivers"))
    end
end
# the member of `T` of the dimension of the quantity type `Q`
function _fitting(T, Q)
    for U in Base.uniontypes(T)
        U <: Unitful.Quantity && isconcretetype(U) && dimension(U) == dimension(Q) && return U
    end
    return nothing
end

# the types of BrewQuiver, by the "type" of their objects
_type_of(v::JSONValue) = _string(_get(v, "type"))

function _read_struct(::Type{T}, v::JSONValue, ingredients) where {T}
    isconcretetype(T) && return _read_fields(T, v, ingredients)
    throw(ArgumentError("cannot read a value of an abstract type from the file of the quiver"))
end
_read_struct(::Type{Liquid}, v::JSONValue, ingredients) = _read_liquid(v, ingredients)
_read_struct(::Type{Contents}, v::JSONValue, ingredients) = _read_contents(v, ingredients)

function _read_struct(::Type{AbstractArrow}, v::JSONValue, ingredients)::AbstractArrow
    t = _type_of(v)
    t == "Transfer" && return _read_fields(Transfer, v, ingredients)
    t == "Drain" && return _read_fields(Drain, v, ingredients)
    t == "MashRest" && return _read_fields(MashRest, v, ingredients)
    t == "Boil" && return _read_fields(Boil, v, ingredients)
    t == "Chill" && return _read_fields(Chill, v, ingredients)
    t == "Ferment" && return _read_fields(Ferment, v, ingredients)
    t == "Prime" && return _read_prime(v, ingredients)
    t == "Carbonate" && return _read_fields(Carbonate, v, ingredients)
    return _read_registered(AbstractArrow, v, ingredients)
end

function _read_prime(v::JSONValue, ingredients)
    s, time = _get(v, "sugar"), _read(fieldtype(Prime{CornSugar}, :time), _get(v, "time"), ingredients)
    t = _type_of(s)
    t == "CornSugar" && return Prime(CornSugar(), time)
    t == "Sucrose" && return Prime(Sucrose(), time)
    t == "Glucose" && return Prime(Glucose(), time)
    t == "PrimingSugar" && return Prime(_read_fields(PrimingSugar, s, ingredients), time)
    return _read_registered(AbstractArrow, v, ingredients)
end

function _read_struct(::Type{AbstractTiming}, v::JSONValue, ingredients)::AbstractTiming
    t = _type_of(v)
    t == "Remaining" && return _read_fields(Remaining, v, ingredients)
    t == "At" && return _read_fields(At, v, ingredients)
    return _read_registered(AbstractTiming, v, ingredients)
end

function _read_struct(::Type{AbstractSolid}, v::JSONValue, ingredients)::AbstractSolid
    t = _type_of(v)
    (t == "Addition" || t == "Portion") && return _read_addition(v, ingredients)
    t == "Residue" && return _read_fields(Residue, v, ingredients)
    t == "HopMatter" && return _read_fields(HopMatter, v, ingredients)
    t == "YeastCake" && return _read_fields(YeastCake, v, ingredients)
    return _read_registered(AbstractSolid, v, ingredients)
end

# the portions refer to their ingredient by name
function _read_addition(v::JSONValue, ingredients)::AbstractSolid
    name = _string(_get(v, "ingredient"))
    i = get(ingredients, name, nothing)
    i === nothing && throw(ArgumentError("the ingredient \"$name\" is not in the file"))
    amount = _read(Union{KgQ, Float64}, _get(v, "amount"), ingredients)
    timing = _read(Union{Nothing, AbstractTiming}, _get(v, "timing"), ingredients)
    return _on_ingredient(x -> _new_addition(x, amount, timing), i)
end
_new_addition(i, amount::Union{KgQ, Float64}, timing) =
    amount isa KgQ ? Addition(i, amount, timing) : Addition(i, amount::Float64, timing)

# a type registered with `register_json_type`, by its "type" (natively)
_read_registered(::Type{T}, v::JSONValue, ingredients) where {T} =
    _on_other(x -> _fromjs(T, _plain(x), ingredients)::T, v)

# an object of the type `S`, from its fields
@generated function _read_fields(::Type{S}, v::JSONValue, ingredients) where {S}
    args = [:(_read($(fieldtype(S, f)), _field(v, $(String(f))), ingredients)) for f in fieldnames(S)]
    return :($S($(args...)))
end

# versions 1 and 2 of the format: liquids with a `temperature`, and contents without the heat
# of their solids, which were at the temperature of their liquid
function _read_liquid(v::JSONValue, ingredients)
    if _haskey(v, "heat")
        return _read_fields(Liquid, v, ingredients)
    end
    l = Liquid(_read(KgQ, _field(v, "water"), ingredients), _read(KgQ, _field(v, "extract"), ingredients),
               _read(KgQ, _field(v, "alcohol"), ingredients), _read(MgQ, _field(v, "isoalpha"), ingredients),
               _read(Float64, _field(v, "color"), ingredients), _read(GQ, _field(v, "co2"), ingredients),
               0.0u"kJ", _read(Minerals, _field(v, "minerals"), ingredients))
    t = _get(v, "temperature")
    return _is_null(t) ? l : with_temperature(l, _read(CQ, t, ingredients))
end
function _read_contents(v::JSONValue, ingredients)
    _haskey(v, "solids_heat") && return _read_fields(Contents, v, ingredients)
    return Contents(_read(Liquid, _field(v, "liquid"), ingredients),
                    _read(Vector{AbstractSolid}, _field(v, "solids"), ingredients))
end

# a field of an object, or its name in version 1 of the format
function _field(v::JSONValue, f::String)
    f == "liquid" && !_haskey(v, "liquid") && return _get(v, "liquor")
    return _get(v, f)
end

# Ingredients: as BeerJSON catalogue records, by name
function _ingredients(q::Quiver)
    byname = Dict{String, AbstractIngredient}()
    for n in nodes(q), s in solids(q[n].initial)
        s isa Addition || continue
        i = s.ingredient
        haskey(byname, i.name) && byname[i.name] != i && throw(ArgumentError(
            "two different ingredients are named $(repr(i.name)): rename one to write the quiver"))
        byname[i.name] = i
    end
    records(T) = [let r = _record(i, nothing)
                      i isa Fermentable && i.buffering !== nothing && (r._extra["buffering"] = i.buffering)
                      BJ.todict(r)
                  end for i in sort!([i for i in values(byname) if i isa T]; by = i -> i.name)]
    return Dict{String, Any}("fermentables" => records(Fermentable),
                             "hop_varieties" => records(Hop), "cultures" => records(Culture))
end

# the ingredients of the file, read from their BeerJSON records
function _read_ingredients(d::JSONValue)
    out = _Ingredients()
    for x in _elements(_get(d, "fermentables"))
        f = _read_fermentable(x)
        out[f.name] = f
    end
    for x in _elements(_get(d, "hop_varieties"))
        h = _read_hop(x)
        out[h.name] = h
    end
    for x in _elements(_get(d, "cultures"))
        c = _read_culture(x)
        out[c.name] = c
    end
    return out
end

# The BeerJSON records of the ingredients, as `Fermentable(r)`, `Hop(r)` and `Culture(r)` of
# the records BeerJSON.jl reads (beerjson.jl), with the units of BeerJSON (`BJ.quantity`)

function _bj_value(v::JSONValue, what::String)
    _isobject(v) || throw(ArgumentError("the $what of an ingredient of the file is missing"))
    return _float(_get(v, "value")), _string(_get(v, "unit"))
end
function _bj_percent(v::JSONValue, what::String)
    x, u = _bj_value(v, what)
    u == "%" || throw(ArgumentError("the $what of an ingredient is in \"$u\", not \"%\""))
    return x * u"percent"
end
function _bj_color(v::JSONValue)
    x, u = _bj_value(v, "color")
    u == "SRM" && return uconvert(u"SRM", float(x * u"SRM"))
    u == "EBC" && return uconvert(u"SRM", float(x * u"EBC"))
    u == "Lovi" && return uconvert(u"SRM", float(x * u"°L"))
    throw(ArgumentError("\"$u\" is not a BeerJSON unit of color"))
end
# (the potential, as a yield fraction: a potential in sg above 2 is read as in gu, see
# `_potential`)
function _bj_potential_yield(v::JSONValue)
    x, u = _bj_value(v, "potential")
    u == "sg" && return _fraction(yield_from_potential(_potential_fixed(x * u"sg")))
    u == "plato" && return _fraction(yield_from_potential(x * u"°P"))
    u == "brix" && return _fraction(yield_from_potential(x * u"Brix"))
    throw(ArgumentError("\"$u\" is not a BeerJSON unit of gravity"))
end

function _read_fermentable(x::JSONValue)
    name = _string(_get(x, "name"))
    kind = get(FERMENTABLE_KINDS, _string(_get(x, "type")), nothing)
    kind === nothing && throw(ArgumentError("the fermentable \"$name\" has an unknown type"))
    y = _get(x, "yield")
    fine, potential = _get(y, "fine_grind"), _get(y, "potential")
    yield = if !_is_null(fine)
        _fraction(_bj_percent(fine, "fine grind yield"))
    elseif !_is_null(potential)
        _bj_potential_yield(potential)
    else
        throw(ArgumentError("the fermentable \"$name\" has no fine grind yield nor potential"))
    end
    m = _get(x, "moisture")
    moisture = _fraction(_is_null(m) ? (kind === :grain ? 4u"percent" : 0u"percent") :
                                       _bj_percent(m, "moisture"))
    d = _get(x, "di_ph")
    di_ph = _is_null(d) ? nothing : _float(_get(d, "value"))
    b = _get(x, "buffering")
    buffering = _is_null(b) ? nothing : _float(b)
    return Fermentable(name, kind, yield, _bj_color(_get(x, "color")), moisture, di_ph, buffering)
end

function _read_hop(x::JSONValue)
    f = _get(x, "form")
    form = _is_null(f) ? :pellet : get(HOP_FORMS, _string(f), nothing)
    form === nothing && throw(ArgumentError("the hop form \"$(_string(f))\" is not known"))
    return Hop(_string(_get(x, "name")), _fraction(_bj_percent(_get(x, "alpha_acid"), "alpha acid")), form)
end

function _read_culture(x::JSONValue)
    name = _string(_get(x, "name"))
    r = _get(x, "attenuation_range")
    _is_null(r) && throw(ArgumentError(
        "the culture \"$name\" has no attenuation; give it with the keyword `attenuation`"))
    a = (_bj_percent(_get(r, "minimum"), "attenuation") + _bj_percent(_get(r, "maximum"), "attenuation")) / 2
    return Culture(name, _fraction(a), Symbol(_string(_get(x, "type"))), Symbol(_string(_get(x, "form"))))
end

# the values computed by a brew, for the readers of the file
function _computed(res::BrewResult, n::Symbol)
    c = res[n]
    iszero(mass(c.liquid)) && return nothing
    eq, color = res.models.gravity, res.models.color
    d = Dict{String, Any}(
        "volume" => _tojs(uconvert(u"L", volume(c; eq))),
        "gravity" => _tojs(gravity(c; eq)), "original_gravity" => _tojs(original_gravity(c; eq)),
        "abv" => _tojs(uconvert(u"percent", abv(res.models.abv, c; eq))), "ibu" => _tojs(ibu(c; eq)),
        "color" => _tojs(srm(color, c; eq)), "carbonation" => _tojs(carbonation(c; eq)),
        "temperature" => _tojs(temperature(c)))
    if any(s -> s isa Addition{Fermentable, KgQ} && !soluble(s.ingredient), c.solids)
        d["mash_ph"] = Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
            mash_ph(c)
        end
    end
    return d
end

function _document(q::Quiver, res)
    order = nodes(q)
    rank = Dict(n => k for (k, n) in enumerate(sort(order; by = n -> q.rank[n])))
    meta = Dict{String, Any}("format" => "BrewQuiver", "format_version" => FORMAT_VERSION,
        "brewquiver_version" => string(pkgversion(@__MODULE__)),
        "ingredients" => _ingredients(q),
        "equipment" => Dict{String, Any}(String(k) => _tojs(v) for (k, v) in q.equipment))
    if res !== nothing
        meta["computed"] = Dict{String, Any}(
            "models" => Dict{String, Any}(String(k) => string(nameof(typeof(v))) for (k, v) in pairs(res.models)),
            "brewquiver_version" => string(pkgversion(@__MODULE__)))
    end
    nodes_ = Dict{String, Any}()
    for n in order
        node = q[n]
        m = Dict{String, Any}("rank" => rank[n])
        # the stages filled by arrows start empty
        node.initial ≈ Contents() || (m["initial"] = _tojs(node.initial))
        node.vessel === nothing || (m["vessel"] = String(node.vessel))
        isempty(node.view) || (m["view"] = node.view)
        if res !== nothing && haskey(res.nodes, n)
            c = _computed(res, n)
            c === nothing || (m["computed"] = c)
        end
        nodes_[String(n)] = Dict{String, Any}("label" => String(n), "metadata" => m)
    end
    edges = [Dict{String, Any}("source" => String(s), "target" => String(d),
                               "relation" => string(nameof(typeof(a))),
                               "metadata" => Dict{String, Any}("arrow" => _tojs(a)))
             for n in order for (s, d, a) in arrows(q) if s == n]
    return Dict{String, Any}("graph" => Dict{String, Any}("type" => "brewquiver", "directed" => true,
        "metadata" => meta, "nodes" => nodes_, "edges" => edges))
end

"""
    writejson(path_or_io, q::Quiver; results = nothing)

Writes the quiver `q` as a JSON Graph Format (JGF) document: its nodes (with their initial
contents, vessel, and the free data of [`nodeview`](@ref)), its arrows as edges, in order,
its equipment, and its ingredients as BeerJSON catalogue records. With the brew `results` of
`q`, each node also gets the values `computed` by it (volume, gravities, alcohol,
bitterness, color, carbonation, temperature, and the mash pH of mashes), for other readers
of the file; [`readjson`](@ref) ignores them, and they are computed again by [`brew`](@ref).

```julia
writejson("bitter.quiver.json", q; results = brew(q))
q = readjson(Quiver, "bitter.quiver.json")
```
"""
function BJ.writejson(io::IO, q::Quiver; results::Union{Nothing, BrewResult} = nothing)
    JSON.json(io, _document(q, results); pretty = true)
    return nothing
end
function BJ.writejson(path::AbstractString, q::Quiver; kwargs...)
    open(io -> BJ.writejson(io, q; kwargs...), path, "w")
    return path
end

"""
    readjson(Quiver, path_or_io)

The quiver of a file written by [`writejson`](@ref) (see there for the format). The values
computed by a brew, if any, are ignored.
"""
BJ.readjson(::Type{Quiver}, path::AbstractString) = open(io -> BJ.readjson(Quiver, io), path)
BJ.readjson(::Type{Quiver}, io::IO) = _read_quiver(parse_json(read(io, String)))

function _read_quiver(doc::JSONValue)
    g = _get(doc, "graph")
    _is_null(g) && throw(ArgumentError("this is not a file of a quiver: it has no \"graph\""))
    meta = _get(g, "metadata")
    v = _get(meta, "format_version")
    v.kind == _INT && v.int ≤ FORMAT_VERSION || throw(ArgumentError(
        "the file of the quiver has the format version $(_version_string(v)); this BrewQuiver " *
        "reads up to $FORMAT_VERSION"))
    ingredients = _read_ingredients(_get(meta, "ingredients"))
    q = Quiver()
    for (name, e) in _entries(_get(meta, "equipment"))
        equip!(q, Symbol(name), _read(Vessel, e, ingredients))
    end
    ns = sort(_entries(_get(g, "nodes")); by = p -> _int(_get(_get(p.second, "metadata"), "rank")))
    for (label, node) in ns
        m = _get(node, "metadata")
        vessel = _get(m, "vessel")
        initial = _haskey(m, "initial") ? _read(Contents, _get(m, "initial"), ingredients) : Contents()
        add!(q, Symbol(label), initial; vessel = _is_null(vessel) ? nothing : Symbol(_string(vessel)))
        if _haskey(m, "view")
            view = nodeview(q, Symbol(label))
            for (k, x) in _entries(_get(m, "view"))
                view[k] = _plain(x)
            end
        end
    end
    for e in _elements(_get(g, "edges"))
        a = _read(AbstractArrow, _get(_get(e, "metadata"), "arrow"), ingredients)
        source, target = Symbol(_string(_get(e, "source"))), Symbol(_string(_get(e, "target")))
        _on_arrow(x -> connect!(q, source => target, x), a)
    end
    return q
end
# (the version in the error, as `repr` of the value JSON.jl parses)
_version_string(v::JSONValue) = v.kind == _NULL ? "nothing" : v.kind == _INT ? string(v.int) :
                                v.kind == _FLOAT ? string(v.float) : v.kind == _STRING ? "\"" * v.string * "\"" : "?"

"""
    readjson(Library, path)

The [`Library`](@ref) of a BeerJSON document, as `Library(path)`.
"""
BJ.readjson(::Type{Library}, path::AbstractString) = Library(path)
