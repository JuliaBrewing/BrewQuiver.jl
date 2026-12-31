# Files of quivers: a quiver as a JSON Graph Format (JGF) document, with its ingredients as
# BeerJSON catalogue records, read and written with `readjson` and `writejson` (the
# functions of BeerJSON.jl, with methods for quivers, brew results and libraries).
#
# The document:
#
#     {"graph": {
#         "type": "brewquiver", "directed": true,
#         "metadata": {"format": "BrewQuiver", "format_version": 4, "brewquiver_version": ...,
#                      "brew": {"name": ..., "author": ..., "date": ...},   (optional)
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
# 4: the `"brew"` of the metadata, the brew's name, author and date (the earlier versions
# have none, and a quiver read from them has no name; still read)
const FORMAT_VERSION = 4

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
    # the types of BrewQuiver are also written field by field, as the reader reads them
    @eval _json_value(x::$T) = _json_struct(x)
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

# Writing the document: the quiver as a `JSONValue` (src/json.jl), built over the types of
# BrewQuiver so that it compiles to WebAssembly, as the reader does (see "WebAssembly" in
# CONTRIBUTING.md); the types registered by users are written by `_tojs`, natively.

# the version of BrewQuiver written in the files (`pkgversion` reads the project of the
# module at run time)
const _VERSION_WRITTEN = string(pkgversion(@__MODULE__))

#     @_json_free x
#
# The JSON value of a free value (the `view` of a node, a type registered by a user), whose
# type is only known at run time: the chain of `isa` is written where the value is read, so
# that no function is called on a value of an abstract type.
macro _json_free(x)
    quote
        v = $(esc(x))
        v === nothing ? JSON_NULL :
        v isa Bool ? _jbool(v) :
        v isa Int64 ? _jint(v) :
        v isa Float64 ? _jfloat(v) :
        v isa String ? _jstring(v) :
        v isa Vector{Float64} ? _json_value(v) :
        v isa Vector{Int64} ? _json_value(v) :
        v isa Vector{String} ? _json_value(v) :
        v isa Vector{Bool} ? _json_value(v) :
        v isa Vector{Any} ? _json_free_array(v) :
        v isa Dict{String, Any} ? _json_free_object(v) :
        v isa JSON.Object{String, Any} ? _json_free_entries(v) :
        _fail(() -> "this value cannot be written to a file of quivers: free data holds " *
                    "numbers, strings, true or false, and lists and objects of those")
    end
end

function _json_free_array(a::Vector{Any})
    out = JSONValue[]
    for x in a
        push!(out, @_json_free x)
    end
    return _jarray(out)
end
# (by their keys, so that the same data is written the same way)
function _json_free_object(d::Dict{String, Any})
    o = Pair{String, JSONValue}[]
    for k in sort!(collect(keys(d)))
        push!(o, k => @_json_free d[k])
    end
    return _jobject(o)
end
# (the objects read from a file, in the order they were read in)
function _json_free_entries(d::JSON.Object{String, Any})
    o = Pair{String, JSONValue}[]
    for (k, x) in d
        push!(o, k => @_json_free x)
    end
    return _jobject(o)
end

# a quantity, in the unit of its type, as `{"unit": ..., "value": ...}`
@generated function _json_quantity(x::Unitful.Quantity)
    u = unit(x)
    for (n, v) in _UNITS
        v == u && return :(_jobject(["unit" => _jstring($n),
                                     "value" => _jfloat(Float64(ustrip(x)))]))
    end
    return :(throw(ArgumentError($("a quantity in $u cannot be written to a file of quivers"))))
end

# The JSON value of a value of a type of BrewQuiver: the scalars, the quantities, the
# vectors, and the structs as objects of their fields (`_json_struct`, by the types
# registered above). A value of another type is written by `_tojs`, natively.
_json_value(x::Bool) = _jbool(x)
_json_value(x::Int64) = _jint(x)
_json_value(x::Float64) = _jfloat(x)
_json_value(x::String) = _jstring(x)
_json_value(x::Symbol) = _jstring(String(x))
_json_value(x::Unitful.Quantity) = _json_quantity(x)
function _json_value(x::Vector{E}) where {E}
    a = JSONValue[]
    for v in x
        push!(a, _json_value(v))
    end
    return _jarray(a)
end
_json_value(x::Vector{Any}) = _json_free_array(x)
_json_value(x::Vector{AbstractSolid}) = _json_solids(x)
_json_value(x::Addition) = _json_addition(x)
_json_value(x::T) where {T} = @_json_free _tojs(x)

function _json_solids(solids::Vector{AbstractSolid})
    a = JSONValue[]
    for s in solids
        push!(a, _on_solid(_json_value, s)::JSONValue)
    end
    return _jarray(a)
end

# the name of the type of a value, as its `"type"` and the `"relation"` of an arrow
@generated _type_name(x) = :($(string(nameof(x))))

# an object of the fields of a struct, in their order, with its `"type"`: each field is read
# by its name, with its own type, and the fields of an abstract type go through the closed
# sets
@generated function _json_struct(x::T) where {T}
    body = Expr[]
    for f in fieldnames(T)
        v = Symbol("v_", f)
        push!(body, :($v = getfield(x, $(QuoteNode(f)))))
        for U in Base.uniontypes(fieldtype(T, f))
            U === Nothing && continue
            push!(body, :($v isa $U && push!(o, $(String(f)) => $(_json_field(U, v)))))
        end
    end
    return quote
        o = Pair{String, JSONValue}[]
        push!(o, "type" => _jstring($(string(nameof(T)))))
        $(body...)
        _jobject(o)
    end
end

# how a field of the type `U` is written: a value of an abstract type goes through its
# closed set, called where the field is read (src/closed.jl)
function _json_field(U, v)
    isconcretetype(U) && return :(_json_value($v))
    U <: AbstractArrow && return :(_on_arrow(_json_value, $v)::JSONValue)
    U <: AbstractSolid && return :(_on_solid(_json_value, $v)::JSONValue)
    U <: AbstractTiming && return :(_on_timing(_json_value, $v)::JSONValue)
    throw(ArgumentError("a field of the type $U cannot be written to a file of quivers: add " *
                        "it to `_json_field`, with a closed set of types (src/closed.jl)"))
end

# the portions refer to their ingredient by name
function _json_addition(p::Addition)
    o = Pair{String, JSONValue}[]
    push!(o, "type" => _jstring("Addition"))
    push!(o, "ingredient" => _jstring(p.ingredient.name))
    push!(o, "amount" => _json_value(p.amount))
    t = p.timing
    push!(o, "timing" => t === nothing ? JSON_NULL : _on_timing(_json_value, t)::JSONValue)
    return _jobject(o)
end

# Ingredients: as BeerJSON catalogue records, by name, as `_record` builds them for
# BeerJSON.jl (src/library.jl), written here field by field

function _ingredients_json(q::Quiver)
    fermentables, hops, cultures = Dict{String, Fermentable}(), Dict{String, Hop}(),
                                   Dict{String, Culture}()
    for n in nodes(q), s in solids(q[n].initial)
        _on_solid(x -> _catalogue!(fermentables, hops, cultures, x), s)
    end
    o = Pair{String, JSONValue}[]
    push!(o, "fermentables" => _json_fermentables(fermentables))
    push!(o, "hop_varieties" => _json_hops(hops))
    push!(o, "cultures" => _json_cultures(cultures))
    return _jobject(o)
end

# the ingredients of the lots, by name; the other solids carry none
_catalogue!(fs, hs, cs, s::Addition) = _catalogue!(fs, hs, cs, s.ingredient)
_catalogue!(fs, hs, cs, s::AbstractSolid) = nothing
function _catalogue!(fs::Dict{String, Fermentable}, hs, cs, i::Fermentable)
    (haskey(hs, i.name) || haskey(cs, i.name)) && _two_ingredients(i.name)
    f = get(fs, i.name, nothing)
    f === nothing || f == i || _two_ingredients(i.name)
    fs[i.name] = i
    return nothing
end
function _catalogue!(fs, hs::Dict{String, Hop}, cs, i::Hop)
    (haskey(fs, i.name) || haskey(cs, i.name)) && _two_ingredients(i.name)
    h = get(hs, i.name, nothing)
    h === nothing || h == i || _two_ingredients(i.name)
    hs[i.name] = i
    return nothing
end
function _catalogue!(fs, hs, cs::Dict{String, Culture}, i::Culture)
    (haskey(fs, i.name) || haskey(hs, i.name)) && _two_ingredients(i.name)
    c = get(cs, i.name, nothing)
    c === nothing || c == i || _two_ingredients(i.name)
    cs[i.name] = i
    return nothing
end
# (the salts and the acids are in the minerals of the liquid, not in the catalogue)
_catalogue!(fs, hs, cs, i::AbstractIngredient) = nothing

_two_ingredients(name::String) = _fail(() -> "two different ingredients are named " *
                                             "$(repr(name)): rename one to write the quiver")

function _json_fermentables(fs::Dict{String, Fermentable})
    a = JSONValue[]
    for name in sort!(collect(keys(fs)))
        push!(a, _json_fermentable(fs[name]))
    end
    return _jarray(a)
end
function _json_hops(hs::Dict{String, Hop})
    a = JSONValue[]
    for name in sort!(collect(keys(hs)))
        push!(a, _json_hop(hs[name]))
    end
    return _jarray(a)
end
function _json_cultures(cs::Dict{String, Culture})
    a = JSONValue[]
    for name in sort!(collect(keys(cs)))
        push!(a, _json_culture(cs[name]))
    end
    return _jarray(a)
end

# the yield as the fine grind percentage, the color in SRM, the moisture in percent, and the
# buffering of a grain as an extension of BeerJSON (as `writejson` writes a `Library`)
function _json_fermentable(f::Fermentable)
    o = Pair{String, JSONValue}[]
    push!(o, "name" => _jstring(f.name))
    push!(o, "type" => _jstring(_KINDS[f.kind]))
    push!(o, "yield" => _jobject(["fine_grind" => _json_percent(100f.yield)]))
    push!(o, "color" => _jobject(["unit" => _jstring("SRM"),
                                  "value" => _jfloat(ustrip(u"SRM", f.color))]))
    push!(o, "moisture" => _json_percent(100f.moisture))
    d = f.di_ph
    d === nothing || push!(o, "di_ph" => _jobject(["unit" => _jstring("pH"),
                                                   "value" => _jfloat(d)]))
    b = f.buffering
    b === nothing || push!(o, "buffering" => _jfloat(b))
    return _jobject(o)
end

function _json_hop(h::Hop)
    o = Pair{String, JSONValue}[]
    push!(o, "name" => _jstring(h.name))
    push!(o, "form" => _jstring(get(_FORMS, h.form, "pellet")))
    push!(o, "alpha_acid" => _json_percent(100h.alpha))
    return _jobject(o)
end

function _json_culture(c::Culture)
    o = Pair{String, JSONValue}[]
    push!(o, "name" => _jstring(c.name))
    push!(o, "type" => _jstring(String(c.kind)))
    push!(o, "form" => _jstring(String(c.form)))
    a = _json_percent(100c.attenuation)
    push!(o, "attenuation_range" => _jobject(["minimum" => a, "maximum" => a]))
    return _jobject(o)
end

_json_percent(x::Float64) = _jobject(["unit" => _jstring("%"), "value" => _jfloat(x)])

# the values computed by a brew, for the readers of the file (null for an empty stage)
_computed_json(res::BrewResult, n::Symbol) =
    _on_gravity(e -> _computed_json(res, n, e), res.models.gravity)

function _computed_json(res::BrewResult, n::Symbol, eq)
    c = res[n]
    iszero(mass(c.liquid)) && return JSON_NULL
    color = res.models.color
    o = Pair{String, JSONValue}[]
    push!(o, "volume" => _json_quantity(uconvert(u"L", volume(c; eq))))
    push!(o, "gravity" => _json_quantity(gravity(c; eq)))
    push!(o, "original_gravity" => _json_quantity(original_gravity(c; eq)))
    push!(o, "abv" => _json_quantity(uconvert(u"percent",
                                              _on_abv(m -> abv(m, c; eq), res.models.abv))))
    push!(o, "ibu" => _json_quantity(ibu(c; eq)))
    push!(o, "color" => _json_quantity(_on_color(m -> srm(m, c; eq), color)))
    push!(o, "carbonation" => _json_quantity(carbonation(c; eq)))
    push!(o, "temperature" => _json_quantity(temperature(c)))
    _mashed(c) && push!(o, "mash_ph" => _jfloat(_quiet_mash_ph(c)))
    return _jobject(o)
end

# whether the contents hold grains to mash, whose pH is computed for the readers of the file
function _mashed(c::Contents)
    for s in c.solids
        _on_solid(_is_mash_grain, s) && return true
    end
    return false
end
_is_mash_grain(s::Addition{Fermentable, KgQ}) = !soluble(s.ingredient)
_is_mash_grain(s::AbstractSolid) = false

# (the warning of `mash_ph` about a grain with no distilled water pH belongs to whoever
# brews, not to the file; the WebAssembly build has no logging, and silences it in
# `_warn`)
_quiet_mash_ph(c::Contents) =
    Base.CoreLogging.with_logger(() -> _mash_ph(c), Base.CoreLogging.NullLogger())
_mash_ph(c::Contents) = mash_ph(c)

# the models of the brew, by their names (each read through its closed set: the fields of a
# `Models` hold the models behind their abstract types)
function _models_json(m::Models)
    o = Pair{String, JSONValue}[]
    push!(o, "gravity" => _jstring(_on_gravity(model_name, m.gravity)))
    push!(o, "bitterness" => _jstring(_on_bitterness(model_name, m.bitterness)))
    push!(o, "color" => _jstring(_on_color(model_name, m.color)))
    push!(o, "abv" => _jstring(_on_abv(model_name, m.abv)))
    push!(o, "refractometer" => _jstring(_on_refractometer(model_name, m.refractometer)))
    return _jobject(o)
end

# the equipment of the vessels, by name (as strings: the names of symbols are not compared
# in the WebAssembly build)
function _equipment_json(q::Quiver)
    es = Pair{String, Vessel}[]
    for (name, v) in q.equipment
        push!(es, String(name) => v)
    end
    sort!(es; by = first)
    o = Pair{String, JSONValue}[]
    for (name, v) in es
        push!(o, name => _json_value(v))
    end
    return _jobject(o)
end

# whether the node starts empty, as the stages filled by arrows do: `c ≈ Contents()`, which
# compares the solids through a dictionary of `Any`
_starts_empty(c::Contents) = isempty(c.solids) && c.liquid ≈ zero(Liquid)

# the nodes of the quiver, in topological order, with their rank in the order they were
# added in (which the reader sorts them by)
function _nodes_json(q::Quiver, res, order::Vector{Symbol})
    ranks = Dict{Symbol, Int}()
    for (k, n) in enumerate(sort(order; by = n -> q.rank[n]))
        ranks[n] = k
    end
    ns = Pair{String, JSONValue}[]
    for n in order
        node = q[n]
        m = Pair{String, JSONValue}[]
        push!(m, "rank" => _jint(ranks[n]))
        # the stages filled by arrows start empty
        _starts_empty(node.initial) || push!(m, "initial" => _json_value(node.initial))
        v = node.vessel
        v === nothing || push!(m, "vessel" => _jstring(String(v)))
        isempty(node.view) || push!(m, "view" => _json_free_object(node.view))
        _computed_into!(m, res, n)
        push!(ns, String(n) => _jobject(["label" => _jstring(String(n)),
                                         "metadata" => _jobject(m)]))
    end
    return _jobject(ns)
end

_computed_into!(m, ::Nothing, n::Symbol) = nothing
function _computed_into!(m, res::BrewResult, n::Symbol)
    haskey(res.nodes, n) || return nothing
    c = _computed_json(res, n)
    _is_null(c) || push!(m, "computed" => c)
    return nothing
end

function _edges_json(q::Quiver, order::Vector{Symbol})
    edges = JSONValue[]
    for n in order, (s, d, a) in arrows(q)
        s == n || continue
        e = Pair{String, JSONValue}[]
        push!(e, "source" => _jstring(String(s)))
        push!(e, "target" => _jstring(String(d)))
        push!(e, "relation" => _jstring(_on_arrow(_type_name, a)::String))
        push!(e, "metadata" => _jobject(["arrow" => _on_arrow(_json_value, a)::JSONValue]))
        push!(edges, _jobject(e))
    end
    return _jarray(edges)
end

function _document_json(q::Quiver, res)
    order = nodes(q)
    meta = Pair{String, JSONValue}[]
    push!(meta, "format" => _jstring("BrewQuiver"))
    push!(meta, "format_version" => _jint(FORMAT_VERSION))
    push!(meta, "brewquiver_version" => _jstring(_VERSION_WRITTEN))
    _brew_into!(meta, q)
    push!(meta, "ingredients" => _ingredients_json(q))
    push!(meta, "equipment" => _equipment_json(q))
    _models_into!(meta, res)
    graph = Pair{String, JSONValue}[]
    push!(graph, "type" => _jstring("brewquiver"))
    push!(graph, "directed" => _jbool(true))
    push!(graph, "metadata" => _jobject(meta))
    push!(graph, "nodes" => _nodes_json(q, res, order))
    push!(graph, "edges" => _edges_json(q, order))
    return _jobject(["graph" => _jobject(graph)])
end
# the brew's name, author and date, written when it has any of them
function _brew_into!(meta, q::Quiver)
    info = q.info
    isempty(info.name) && isempty(info.author) && isempty(info.date) && return nothing
    o = Pair{String, JSONValue}[]
    isempty(info.name) || push!(o, "name" => _jstring(info.name))
    isempty(info.author) || push!(o, "author" => _jstring(info.author))
    isempty(info.date) || push!(o, "date" => _jstring(info.date))
    push!(meta, "brew" => _jobject(o))
    return nothing
end

# the brew's name, author and date of the metadata of a file (none before version 4)
function _read_brew!(q::Quiver, meta::JSONValue)
    brew = _get(meta, "brew")
    _isobject(brew) || return q
    name, author, date = _get(brew, "name"), _get(brew, "author"), _get(brew, "date")
    _is_null(name) || brewname!(q, _string(name))
    _is_null(author) || brewauthor!(q, _string(author))
    _is_null(date) || brewdate!(q, _string(date))
    return q
end

_models_into!(meta, ::Nothing) = nothing
function _models_into!(meta, res::BrewResult)
    o = Pair{String, JSONValue}[]
    push!(o, "models" => _models_json(res.models))
    push!(o, "brewquiver_version" => _jstring(_VERSION_WRITTEN))
    push!(meta, "computed" => _jobject(o))
    return nothing
end

"""
    writejson(path_or_io, q::Quiver; results = nothing)

Writes the quiver `q` as a JSON Graph Format (JGF) document: its nodes (with their initial
contents, vessel, and the free data of [`nodeview`](@ref)), its arrows as edges, in order,
its equipment, its ingredients as BeerJSON catalogue records, and the brew's own name,
author and date when it has them (see [`brewname`](@ref)). With the brew `results` of
`q`, each node also gets the values `computed` by it (volume, gravities, alcohol,
bitterness, color, carbonation, temperature, and the mash pH of mashes), for other readers
of the file; [`readjson`](@ref) ignores them, and they are computed again by [`brew`](@ref).

```julia
writejson("bitter.quiver.json", q; results = brew(q))
q = readjson(Quiver, "bitter.quiver.json")
```
"""
function BJ.writejson(io::IO, q::Quiver; results = nothing)
    results === nothing || results isa BrewResult || throw(ArgumentError(
        "the `results` of `writejson` are the `BrewResult` of the quiver, or nothing"))
    write(io, json_text(_document_json(q, results)))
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
    _read_brew!(q, meta)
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
