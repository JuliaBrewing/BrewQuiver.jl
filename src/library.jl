# An ingredient library and inventory: the ingredients known by name, with what is in
# stock, loaded from and written to BeerJSON documents, and checked against brews.

# The amount of an ingredient in stock: a mass, a volume, a count, or none, as one concrete
# type. A `Dict{String, Any}` of amounts would not compile to WebAssembly (see "WebAssembly"
# in CONTRIBUTING.md); `_stock` makes one of an amount, and `_amount_of` reads it back.
struct Stock
    mass::Union{Nothing, KgQ}
    volume::Union{Nothing, LQ}
    count::Union{Nothing, Float64}
end
Stock() = Stock(nothing, nothing, nothing)

_stock(::Nothing) = Stock()
_stock(s::Stock) = s
_stock(x::Unitful.Mass) = Stock(uconvert(u"kg", float(x)), nothing, nothing)
_stock(x::Unitful.Volume) = Stock(nothing, uconvert(u"L", float(x)), nothing)
_stock(x::Real) = Stock(nothing, nothing, float(x))
_stock(x) = throw(ArgumentError("a stock is a mass, a volume or a count, not $x"))

_amount_of(s::Stock) = s.mass !== nothing ? s.mass : s.volume !== nothing ? s.volume : s.count

"""
    Library()
    Library(sources...)

A library of ingredients ([`Fermentable`](@ref), [`Hop`](@ref), [`Culture`](@ref)) by name,
with their stock: a mass, a volume or a count, or `nothing` when not known. The `sources`
are BeerJSON documents (`BeerJSONParser`) or the paths of BeerJSON files, whose fermentable,
hop and culture records (with their inventory) are loaded in order.

`lib[name]` is an ingredient, to be used in lots (`add!(q, :pale, lib["Pale ale malt"] =>
4u"kg")`); see also [`stock`](@ref), [`lookup`](@ref), [`shortages`](@ref) and
[`consume!`](@ref).
"""
struct Library
    # each kind in a container of its own, read by a method of its own, so that a library
    # reaches the WebAssembly build (see "WebAssembly" in CONTRIBUTING.md)
    fermentables::Dict{String, Fermentable}
    hops::Dict{String, Hop}
    cultures::Dict{String, Culture}
    stock::Dict{String, Stock}
    # (its own constructor, so that `Library(sources...)` takes four sources as well)
    Library(fermentables::Dict{String, Fermentable}, hops::Dict{String, Hop},
            cultures::Dict{String, Culture}, stock::Dict{String, Stock}) =
        new(fermentables, hops, cultures, stock)
end
Library() = Library(Dict{String, Fermentable}(), Dict{String, Hop}(), Dict{String, Culture}(),
                    Dict{String, Stock}())

Library(doc::BJ.BeerJSONParser) = merge!(Library(), doc)
function Library(sources...)
    lib = Library()
    for s in sources
        merge!(lib, s isa AbstractString ? BJ.readjson(BJ.BeerJSONParser, s) : s)
    end
    return lib
end

function Base.getindex(lib::Library, name::AbstractString)
    haskey(lib.fermentables, name) && return lib.fermentables[name]
    haskey(lib.hops, name) && return lib.hops[name]
    haskey(lib.cultures, name) && return lib.cultures[name]
    throw(KeyError(name))
end
Base.haskey(lib::Library, name::AbstractString) =
    haskey(lib.fermentables, name) || haskey(lib.hops, name) || haskey(lib.cultures, name)
Base.keys(lib::Library) = sort!(append!(collect(keys(lib.fermentables)),
                                        keys(lib.hops), keys(lib.cultures)))
Base.length(lib::Library) = length(lib.fermentables) + length(lib.hops) + length(lib.cultures)

"""
    push!(lib::Library, ingredient; stock = nothing)

Adds the `ingredient` (a [`Fermentable`](@ref), a [`Hop`](@ref) or a [`Culture`](@ref)) to
`lib`, by its name, with the amount in `stock` (a mass, a volume, a count, or `nothing` when
not known), replacing an ingredient of the same name.
"""
Base.push!(lib::Library, f::Fermentable; stock = nothing) =
    _push!(lib, lib.fermentables, f, stock)
Base.push!(lib::Library, h::Hop; stock = nothing) = _push!(lib, lib.hops, h, stock)
Base.push!(lib::Library, c::Culture; stock = nothing) = _push!(lib, lib.cultures, c, stock)
Base.push!(lib::Library, i::AbstractIngredient; stock = nothing) = throw(ArgumentError(
    "a library holds fermentables, hops and cultures, not $i"))

function _push!(lib::Library, into::Dict{String, T}, i::T, stock) where {T}
    delete!(lib.fermentables, i.name)             # the name is one ingredient's (of any kind)
    delete!(lib.hops, i.name)
    delete!(lib.cultures, i.name)
    into[i.name] = i
    lib.stock[i.name] = _stock(stock)
    return lib
end

"""
    stock(lib::Library, name)
    stock!(lib::Library, name, amount)

The amount of the ingredient `name` in stock (`nothing` when not known), and setting it.
"""
stock(lib::Library, name::AbstractString) = (lib[name]; _amount_of(lib.stock[name]))
stock!(lib::Library, name::AbstractString, amount) = (lib[name]; lib.stock[name] = _stock(amount); lib)

"""
    lookup(lib::Library, text)

The names of the ingredients of `lib` containing `text`, ignoring case.
"""
lookup(lib::Library, text::AbstractString) =
    [n for n in keys(lib) if occursin(lowercase(text), lowercase(n))]

# the stock in a BeerJSON inventory
_inventory(::Nothing) = nothing
_inventory(x::Union{BJ.FermentableInventoryType, BJ.HopInventoryType}) = _bj_amount(x.amount)
_inventory(x::BJ.CultureInventoryType) =
    something(_bj_amount(x.dry), _bj_amount(x.liquid), _bj_amount(x.slant),
              _bj_amount(x.culture), Some(nothing))

# the count of a culture in stock, an extension of BeerJSON (see `writejson(path, lib)`)
_count(x) = nothing
_count(x::BJ.CultureInformation) = _extra_count(x._extra)
# (the extra properties of a record are a `Dict{String, Any}`, which the WebAssembly build
# cannot read: there, a library has no counts, see ext/BrewQuiverWasmTargetExt.jl)
function _extra_count(extra)
    n = get(extra, "inventory_count", nothing)
    return n isa Real ? float(n) : nothing
end

# the ingredient of a record, or `nothing` when its record is not usable, with a warning
# (`make` is a parameter of the method, so that the WebAssembly build resolves the call to
# it; that build cannot read which error was caught: see the extension)
function _made(make::F, x) where {F}
    try
        return make(x)
    catch e
        e isa ArgumentError || rethrow()
        _warn(() -> "$(repr(x.name)) is left out of the library: $(e.msg)")
        return nothing
    end
end

# the stock of a catalogue record, as one `Stock`: the amount of its inventory (a mass, a
# volume, or a count for a slant of a culture), or the count among its extra properties.
# The amount is resolved here, where its type is tested, so that no value of undetermined
# type is passed to a call (see "WebAssembly" in CONTRIBUTING.md).
function _stock_of(x)
    a = _inventory(x.inventory)
    a isa KgQ && return Stock(a, nothing, nothing)
    a isa LQ && return Stock(nothing, a, nothing)
    a isa Float64 && return Stock(nothing, nothing, a)
    n = _count(x)
    return n === nothing ? Stock() : Stock(nothing, nothing, n)
end

_load!(lib, ::Nothing, make) = lib
function _load!(lib, records, make::F) where {F}
    for x in records
        i = _made(make, x)
        i === nothing && continue
        push!(lib, i; stock = _stock_of(x))
    end
    return lib
end

"""
    merge!(lib::Library, doc::BeerJSONParser)
    merge!(lib::Library, other::Library)

Adds to `lib` the fermentables, hop varieties and cultures of a BeerJSON document, with
their inventory, or the ingredients of another library, replacing those of the same name.
Cultures without attenuation are taken with 75%, with a warning.
"""
function Base.merge!(lib::Library, doc::BJ.BeerJSONParser)
    c = doc.beerjson
    _load!(lib, c.fermentables, Fermentable)
    _load!(lib, c.hop_varieties, Hop)
    _load!(lib, c.cultures, _default_culture)
    return lib
end
# a culture record, with 75% attenuation when it gives none
function _default_culture(x::BJ.CultureInformation)
    x.attenuation_range === nothing &&
        _warn(() -> "the culture $(repr(x.name)) has no attenuation: taken with 75%")
    return Culture(x; attenuation = 75u"percent")
end
function Base.merge!(lib::Library, other::Library)
    for name in keys(other)
        push!(lib, other[name]; stock = other.stock[name])
    end
    return lib
end

"""
    requirements(res::BrewResult, q::Quiver)

What the brew `res` of `q` uses of each ingredient, by name: the amounts of the lots taken
by their arrows (what is left on the shelf is not used), as masses or counts.
"""
function requirements(res::BrewResult, q::Quiver)
    used = Dict{String, Any}()
    for n in res.order
        _issource(q, n) || continue
        for s in solids(q[n].initial)
            s isa Addition || continue
            left = sum((x.amount for x in solids(leftover(res, n))
                        if x isa Addition && x.ingredient == s.ingredient); init = 0 * s.amount)
            amount = s.amount - left
            iszero(amount) && continue
            name = s.ingredient.name
            used[name] = haskey(used, name) ? used[name] + amount : amount
        end
    end
    return used
end

_comparable(a, b) = (a isa Number && b isa Number && !(a isa Unitful.Quantity) && !(b isa Unitful.Quantity)) ||
                    (a isa Unitful.Quantity && b isa Unitful.Quantity && dimension(a) == dimension(b))

"""
    shortages(lib::Library, res::BrewResult, q::Quiver)

The ingredients that the brew `res` of `q` needs (see [`requirements`](@ref)) beyond the
stock of `lib`, as a vector of NamedTuples `(name, needed, available)`: those not in the
library or without a known stock (`available = nothing`), and those with less in stock.
Amounts that cannot be compared (a count of yeast packs and a volume in stock) are not
reported.
"""
function shortages(lib::Library, res::BrewResult, q::Quiver)
    out = @NamedTuple{name::String, needed::Any, available::Any}[]
    for (name, needed) in sort!(collect(requirements(res, q)); by = first)
        available = haskey(lib, name) ? stock(lib, name) : nothing
        if available === nothing
            push!(out, (; name, needed, available))
        elseif _comparable(needed, available) && needed > available
            push!(out, (; name, needed, available))
        end
    end
    return out
end

"""
    consume!(lib::Library, res::BrewResult, q::Quiver)

Takes from the stock of `lib` what the brew `res` of `q` uses (see
[`requirements`](@ref)), down to zero, with a warning for what was short. The ingredients
not in the library, or without a known or comparable stock, are left as they are.
"""
function consume!(lib::Library, res::BrewResult, q::Quiver)
    for (name, needed) in requirements(res, q)
        haskey(lib, name) || continue
        available = stock(lib, name)
        (available === nothing || !_comparable(needed, available)) && continue
        needed > available && @warn "using $needed of $(repr(name)), with $available in stock"
        lib.stock[name] = _stock(max(zero(available), available - needed))
    end
    return lib
end

# Writing the library: the catalogue records of BeerJSON, with their inventory
_bj_inventory(::Nothing) = nothing
_bj_inventory(x::KgQ) = BJ.MassType{_BJI, _BJT}(x)
_bj_inventory(x::LQ) = BJ.VolumeType{_BJI, _BJT}(x)

function _record(f::Fermentable, s)
    inv = s isa Union{KgQ, LQ} ? (amount = _bj_inventory(s),) : nothing
    return BJ.FermentableType{_BJI, _BJT}(name = f.name, type = _KINDS[f.kind],
        yield = (fine_grind = BJ.PercentType{_BJI, _BJT}(100f.yield * u"percent"),),
        color = BJ.ColorType{_BJI, _BJT}(f.color),
        moisture = BJ.PercentType{_BJI, _BJT}(100f.moisture * u"percent"), inventory = inv,
        di_ph = f.di_ph === nothing ? nothing : (unit = "pH", value = f.di_ph))
end
function _record(h::Hop, s)
    inv = s isa Union{KgQ, LQ} ? (amount = _bj_inventory(s),) : nothing
    return BJ.VarietyInformation{_BJI, _BJT}(name = h.name, form = get(_FORMS, h.form, "pellet"),
        alpha_acid = BJ.PercentType{_BJI, _BJT}(100h.alpha * u"percent"), inventory = inv)
end
function _record(c::Culture, s)
    a = BJ.PercentType{_BJI, _BJT}(100c.attenuation * u"percent")
    inv = s isa KgQ ? (dry = _bj_inventory(s),) : s isa LQ ? (liquid = _bj_inventory(s),) : nothing
    r = BJ.CultureInformation{_BJI, _BJT}(name = c.name, type = string(c.kind),
        form = string(c.form), attenuation_range = (minimum = a, maximum = a), inventory = inv)
    s isa Real && (r._extra["inventory_count"] = s)       # packs, vials: not in BeerJSON
    return r
end

"""
    writejson(path, lib::Library)

Writes the ingredients of `lib` to a BeerJSON document at `path`, as fermentables, hop
varieties and cultures, with their stock as inventory. Counts of cultures (packs, vials)
are written under `"inventory_count"`, an extension, since BeerJSON's inventory of cultures
holds masses and volumes; other BeerJSON readers ignore it.
"""
function BJ.writejson(path::AbstractString, lib::Library)
    records(d) = [_record(d[n], stock(lib, n)) for n in sort!(collect(keys(d)))]
    content = Dict{Symbol, Any}(:version => 1.0)
    for (key, d) in ((:fermentables, lib.fermentables), (:hop_varieties, lib.hops),
                     (:cultures, lib.cultures))
        rs = records(d)
        isempty(rs) || (content[key] = rs)
    end
    BJ.writejson(path, BJ.BeerJSONParser{_BJI, _BJT}(beerjson = (; content...)))
    return path
end

function Base.show(io::IO, ::MIME"text/plain", lib::Library)
    print(io, "Library with ", length(lib), length(lib) == 1 ? " ingredient" : " ingredients")
    for n in keys(lib)
        s = stock(lib, n)
        print(io, "\n  ", lib[n], s === nothing ? "" : string(", in stock ",
              s isa Unitful.Quantity ? _amount(s) : string(isinteger(s) ? Int(s) : s, " ×")))
    end
end
