# A JSON value of one concrete type, and a parser of JSON text into it, for the files of
# quivers: unlike the trees of `Any` of JSON.jl, it reads in the WebAssembly build (see
# "WebAssembly" in CONTRIBUTING.md). The numbers are read as JSON.jl reads them: integers as
# `Int64`, the others as the nearest `Float64`, with the float parser of JSON.jl (Parsers.jl).

const _NULL, _BOOL, _INT, _FLOAT, _STRING, _ARRAY, _OBJECT = 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06

struct JSONValue
    kind::UInt8
    bool::Bool
    int::Int64
    float::Float64
    string::String
    array::Vector{JSONValue}
    object::Vector{Pair{String, JSONValue}}   # in the order of the text
end
JSONValue(kind::UInt8; bool = false, int = 0, float = 0.0, string = "",
          array = JSONValue[], object = Pair{String, JSONValue}[]) =
    JSONValue(kind, bool, int, float, string, array, object)

const JSON_NULL = JSONValue(_NULL)

_is_null(v::JSONValue) = v.kind == _NULL
_isobject(v::JSONValue) = v.kind == _OBJECT

# the value of `key` in the object `v`; null when `v` is not an object or has no `key`
function _get(v::JSONValue, key::String)
    v.kind == _OBJECT || return JSON_NULL
    for (k, x) in v.object
        k == key && return x
    end
    return JSON_NULL
end
_haskey(v::JSONValue, key::String) = v.kind == _OBJECT && any(p -> p.first == key, v.object)

# the elements of an array (none for null)
function _elements(v::JSONValue)
    v.kind == _NULL && return JSONValue[]
    v.kind == _ARRAY || throw(ArgumentError("expected an array in the file of the quiver"))
    return v.array
end
# the entries of an object (none for null)
function _entries(v::JSONValue)
    v.kind == _NULL && return Pair{String, JSONValue}[]
    v.kind == _OBJECT || throw(ArgumentError("expected an object in the file of the quiver"))
    return v.object
end

function _string(v::JSONValue)
    v.kind == _STRING || throw(ArgumentError("expected a string in the file of the quiver"))
    return v.string
end
function _float(v::JSONValue)
    v.kind == _FLOAT && return v.float
    v.kind == _INT && return Float64(v.int)
    throw(ArgumentError("expected a number in the file of the quiver"))
end
function _int(v::JSONValue)
    v.kind == _INT || throw(ArgumentError("expected an integer in the file of the quiver"))
    return v.int
end
function _bool(v::JSONValue)
    v.kind == _BOOL || throw(ArgumentError("expected true or false in the file of the quiver"))
    return v.bool
end

# the value as JSON.jl parses it: `JSON.Object`s, `Vector{Any}`, numbers, strings, `nothing`
function _plain(v::JSONValue)::Any
    v.kind == _NULL && return nothing
    v.kind == _BOOL && return v.bool
    v.kind == _INT && return v.int
    v.kind == _FLOAT && return v.float
    v.kind == _STRING && return v.string
    if v.kind == _ARRAY
        a = Any[]
        for x in v.array
            push!(a, _plain(x))
        end
        return a
    end
    o = JSON.Object{String, Any}()
    for (k, x) in v.object
        o[k] = _plain(x)
    end
    return o
end

# Parsing

struct _JSONError <: Exception
    msg::String
end
Base.showerror(io::IO, e::_JSONError) = print(io, "invalid JSON: ", e.msg)

#     parse_json(text::String) -> JSONValue
#
# The JSON value of `text`.
function parse_json(text::String)
    b = codeunits(text)
    v, i = _parse_value(b, _skip(b, 1))
    _skip(b, i) > length(b) || throw(_JSONError("text after the value at byte $i"))
    return v
end

_isspace(c::UInt8) = c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d
function _skip(b, i::Int)
    while i ≤ length(b) && _isspace(b[i])
        i += 1
    end
    return i
end

function _expect(b, i::Int, word::String)
    w = codeunits(word)
    i + length(w) - 1 ≤ length(b) || throw(_JSONError("unexpected end of the text"))
    for k in eachindex(w)
        b[i + k - 1] == w[k] || throw(_JSONError("unexpected character at byte $(i + k - 1)"))
    end
    return i + length(w)
end

function _parse_value(b, i::Int)::Tuple{JSONValue, Int}
    i ≤ length(b) || throw(_JSONError("unexpected end of the text"))
    c = b[i]
    if c == UInt8('{')
        return _parse_object(b, i)
    elseif c == UInt8('[')
        return _parse_array(b, i)
    elseif c == UInt8('"')
        s, j = _parse_string(b, i)
        return JSONValue(_STRING; string = s), j
    elseif c == UInt8('t')
        return JSONValue(_BOOL; bool = true), _expect(b, i, "true")
    elseif c == UInt8('f')
        return JSONValue(_BOOL; bool = false), _expect(b, i, "false")
    elseif c == UInt8('n')
        return JSON_NULL, _expect(b, i, "null")
    elseif c == UInt8('-') || UInt8('0') ≤ c ≤ UInt8('9')
        return _parse_number(b, i)
    end
    throw(_JSONError("unexpected character at byte $i"))
end

function _parse_object(b, i::Int)
    entries = Pair{String, JSONValue}[]
    i = _skip(b, i + 1)
    i ≤ length(b) && b[i] == UInt8('}') && return JSONValue(_OBJECT; object = entries), i + 1
    while true
        i ≤ length(b) && b[i] == UInt8('"') || throw(_JSONError("expected a key at byte $i"))
        k, i = _parse_string(b, i)
        i = _skip(b, i)
        i ≤ length(b) && b[i] == UInt8(':') || throw(_JSONError("expected ':' at byte $i"))
        v, i = _parse_value(b, _skip(b, i + 1))
        push!(entries, k => v)
        i = _skip(b, i)
        i ≤ length(b) || throw(_JSONError("unexpected end of the text"))
        b[i] == UInt8('}') && return JSONValue(_OBJECT; object = entries), i + 1
        b[i] == UInt8(',') || throw(_JSONError("expected ',' or '}' at byte $i"))
        i = _skip(b, i + 1)
    end
end

function _parse_array(b, i::Int)
    elements = JSONValue[]
    i = _skip(b, i + 1)
    i ≤ length(b) && b[i] == UInt8(']') && return JSONValue(_ARRAY; array = elements), i + 1
    while true
        v, i = _parse_value(b, i)
        push!(elements, v)
        i = _skip(b, i)
        i ≤ length(b) || throw(_JSONError("unexpected end of the text"))
        b[i] == UInt8(']') && return JSONValue(_ARRAY; array = elements), i + 1
        b[i] == UInt8(',') || throw(_JSONError("expected ',' or ']' at byte $i"))
        i = _skip(b, i + 1)
    end
end

_isdigit(c::UInt8) = UInt8('0') ≤ c ≤ UInt8('9')

function _parse_number(b, i::Int)
    first = i
    integer = true
    i += b[i] == UInt8('-')
    i ≤ length(b) && _isdigit(b[i]) || throw(_JSONError("invalid number at byte $first"))
    while i ≤ length(b) && _isdigit(b[i])
        i += 1
    end
    if i ≤ length(b) && b[i] == UInt8('.')
        integer = false
        i += 1
        i ≤ length(b) && _isdigit(b[i]) || throw(_JSONError("invalid number at byte $first"))
        while i ≤ length(b) && _isdigit(b[i])
            i += 1
        end
    end
    if i ≤ length(b) && (b[i] == UInt8('e') || b[i] == UInt8('E'))
        integer = false
        i += 1
        i ≤ length(b) && (b[i] == UInt8('+') || b[i] == UInt8('-')) && (i += 1)
        i ≤ length(b) && _isdigit(b[i]) || throw(_JSONError("invalid number at byte $first"))
        while i ≤ length(b) && _isdigit(b[i])
            i += 1
        end
    end
    if integer
        n = _parse_int(b, first, i - 1)
        n === nothing || return JSONValue(_INT; int = n), i
    end
    x, code = Parsers.parsefloat(Float64, b, first, i - 1)
    return JSONValue(_FLOAT; float = x), i
end

# the integer of the digits b[first:last] (with a sign), or nothing when it overflows Int64
function _parse_int(b, first::Int, last::Int)
    negative = b[first] == UInt8('-')
    n = Int64(0)
    for k in (first + negative):last
        d = Int64(b[k] - UInt8('0'))
        if negative
            n < (typemin(Int64) + d) ÷ 10 && return nothing
            n = 10n - d
        else
            n > (typemax(Int64) - d) ÷ 10 && return nothing
            n = 10n + d
        end
    end
    return n
end

function _hexdigit(c::UInt8)
    UInt8('0') ≤ c ≤ UInt8('9') && return UInt32(c - UInt8('0'))
    UInt8('a') ≤ c ≤ UInt8('f') && return UInt32(c - UInt8('a') + 10)
    UInt8('A') ≤ c ≤ UInt8('F') && return UInt32(c - UInt8('A') + 10)
    throw(_JSONError("invalid \\u escape"))
end
function _parse_hex4(b, i::Int)
    i + 3 ≤ length(b) || throw(_JSONError("unexpected end of the text"))
    return (_hexdigit(b[i]) << 12) | (_hexdigit(b[i + 1]) << 8) | (_hexdigit(b[i + 2]) << 4) |
           _hexdigit(b[i + 3])
end

# the UTF-8 bytes of the code point `u`
function _push_utf8!(out::Vector{UInt8}, u::UInt32)
    if u < 0x80
        push!(out, u % UInt8)
    elseif u < 0x800
        push!(out, (0xc0 | (u >> 6)) % UInt8, (0x80 | (u & 0x3f)) % UInt8)
    elseif u < 0x10000
        push!(out, (0xe0 | (u >> 12)) % UInt8, (0x80 | ((u >> 6) & 0x3f)) % UInt8,
              (0x80 | (u & 0x3f)) % UInt8)
    else
        push!(out, (0xf0 | (u >> 18)) % UInt8, (0x80 | ((u >> 12) & 0x3f)) % UInt8,
              (0x80 | ((u >> 6) & 0x3f)) % UInt8, (0x80 | (u & 0x3f)) % UInt8)
    end
    return out
end

function _parse_string(b, i::Int)
    out = UInt8[]
    i += 1
    while true
        i ≤ length(b) || throw(_JSONError("unterminated string"))
        c = b[i]
        if c == UInt8('"')
            return String(out), i + 1
        elseif c == UInt8('\\')
            i + 1 ≤ length(b) || throw(_JSONError("unterminated string"))
            e = b[i + 1]
            i += 2
            if e == UInt8('"') || e == UInt8('\\') || e == UInt8('/')
                push!(out, e)
            elseif e == UInt8('b')
                push!(out, 0x08)
            elseif e == UInt8('f')
                push!(out, 0x0c)
            elseif e == UInt8('n')
                push!(out, 0x0a)
            elseif e == UInt8('r')
                push!(out, 0x0d)
            elseif e == UInt8('t')
                push!(out, 0x09)
            elseif e == UInt8('u')
                u = _parse_hex4(b, i)
                i += 4
                # a surrogate pair
                if 0xd800 ≤ u < 0xdc00 && i + 5 ≤ length(b) && b[i] == UInt8('\\') &&
                   b[i + 1] == UInt8('u')
                    low = _parse_hex4(b, i + 2)
                    if 0xdc00 ≤ low < 0xe000
                        u = 0x10000 + ((u - 0xd800) << 10) + (low - 0xdc00)
                        i += 6
                    end
                end
                _push_utf8!(out, u)
            else
                throw(_JSONError("invalid escape at byte $(i - 1)"))
            end
        else
            push!(out, c)
            i += 1
        end
    end
end

# Building

const _NO_ARRAY = JSONValue[]
const _NO_OBJECT = Pair{String, JSONValue}[]

_jbool(x::Bool) = JSONValue(_BOOL, x, 0, 0.0, "", _NO_ARRAY, _NO_OBJECT)
_jint(x::Int64) = JSONValue(_INT, false, x, 0.0, "", _NO_ARRAY, _NO_OBJECT)
_jfloat(x::Float64) = JSONValue(_FLOAT, false, 0, x, "", _NO_ARRAY, _NO_OBJECT)
_jstring(x::String) = JSONValue(_STRING, false, 0, 0.0, x, _NO_ARRAY, _NO_OBJECT)
_jarray(a::Vector{JSONValue}) = JSONValue(_ARRAY, false, 0, 0.0, "", a, _NO_OBJECT)
_jobject(o::Vector{Pair{String, JSONValue}}) = JSONValue(_OBJECT, false, 0, 0.0, "", _NO_ARRAY, o)

# Writing

#     json_text(v::JSONValue) -> String
#
# The JSON text of `v`, indented by two spaces, with the entries of the objects in their
# order. The numbers are written in the shortest form that reads back as the same `Float64`
# (as `parse_json` reads them), the integers without a decimal point.
function json_text(v::JSONValue)
    out = UInt8[]
    _write_value!(out, v, 0)
    return String(out)
end

function _write_value!(out::Vector{UInt8}, v::JSONValue, indent::Int)
    if v.kind == _NULL
        _write_bytes!(out, "null")
    elseif v.kind == _BOOL
        _write_bytes!(out, v.bool ? "true" : "false")
    elseif v.kind == _INT
        _write_int!(out, v.int)
    elseif v.kind == _FLOAT
        _write_float!(out, v.float)
    elseif v.kind == _STRING
        _write_string!(out, v.string)
    elseif v.kind == _ARRAY
        if isempty(v.array)
            _write_bytes!(out, "[]")
        else
            _write_bytes!(out, "[\n")
            first = true
            for x in v.array
                first || _write_bytes!(out, ",\n")
                first = false
                _write_indent!(out, indent + 1)
                _write_value!(out, x, indent + 1)
            end
            push!(out, 0x0a)
            _write_indent!(out, indent)
            push!(out, UInt8(']'))
        end
    elseif isempty(v.object)
        _write_bytes!(out, "{}")
    else
        _write_bytes!(out, "{\n")
        first = true
        for (k, x) in v.object
            first || _write_bytes!(out, ",\n")
            first = false
            _write_indent!(out, indent + 1)
            _write_string!(out, k)
            _write_bytes!(out, ": ")
            _write_value!(out, x, indent + 1)
        end
        push!(out, 0x0a)
        _write_indent!(out, indent)
        push!(out, UInt8('}'))
    end
    return out
end

function _write_bytes!(out::Vector{UInt8}, s::String)
    for c in codeunits(s)
        push!(out, c)
    end
    return out
end

function _write_indent!(out::Vector{UInt8}, indent::Int)
    for _ in 1:(2indent)
        push!(out, 0x20)
    end
    return out
end

function _write_int!(out::Vector{UInt8}, n::Int64)
    n < 0 && push!(out, UInt8('-'))
    u = n % UInt64
    return _write_digits!(out, n < 0 ? -u : u)
end
function _write_digits!(out::Vector{UInt8}, u::UInt64)
    u ≥ 10 && _write_digits!(out, u ÷ 10)
    push!(out, UInt8('0') + (u % 10) % UInt8)
    return out
end

# the shortest form that reads back as the same number (Ryū, as `print` writes a Float64);
# JSON has no infinities nor NaN
function _write_float!(out::Vector{UInt8}, x::Float64)
    isfinite(x) || _fail(() -> "the number $x cannot be written to a file of quivers")
    n = length(out)
    resize!(out, n + 32)
    pos = Base.Ryu.writeshortest(out, n + 1, x)
    resize!(out, pos - 1)
    return out
end

const _HEX = codeunits("0123456789abcdef")

# the escapes of JSON: the quote, the backslash and the control characters (the text of the
# other characters is written as it is, in UTF-8)
function _write_string!(out::Vector{UInt8}, s::String)
    push!(out, UInt8('"'))
    for c in codeunits(s)
        if c == UInt8('"') || c == UInt8('\\')
            push!(out, UInt8('\\'), c)
        elseif c == 0x08
            _write_bytes!(out, "\\b")
        elseif c == 0x0c
            _write_bytes!(out, "\\f")
        elseif c == 0x0a
            _write_bytes!(out, "\\n")
        elseif c == 0x0d
            _write_bytes!(out, "\\r")
        elseif c == 0x09
            _write_bytes!(out, "\\t")
        elseif c < 0x20
            _write_bytes!(out, "\\u00")
            push!(out, _HEX[(c >> 4) + 1], _HEX[(c & 0x0f) + 1])
        else
            push!(out, c)
        end
    end
    push!(out, UInt8('"'))
    return out
end

