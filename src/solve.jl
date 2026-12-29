# Targets and solving: the parameters of a quiver (amounts of lots, settings of arrows) that
# give chosen values at its nodes (a gravity, a volume, a bitterness, ...), by Newton's
# method on the brews of the quiver.

"""
    AbstractParameter

Supertype of what [`solve!`](@ref) varies: [`Amount`](@ref) and [`Setting`](@ref).
"""
abstract type AbstractParameter end

"""
    Amount(labels::Symbol...)

The amount of the lots `labels`, scaled together by one factor (e.g. a grain bill, keeping
its proportions), with the transfers of masses or volumes leaving them.
"""
struct Amount <: AbstractParameter
    labels::Vector{Symbol}
end
Amount(labels::Symbol...) = Amount(collect(labels))

"""
    Setting(source => destination, field; index = 1)

The numeric `field` of the `index`-th arrow from `source` to `destination`, e.g.
`Setting(:kettle => :wort, :stand)` for the length of a hop stand, or
`Setting(:bright1 => :esb, :amount)` for the fraction of a blend.
"""
struct Setting <: AbstractParameter
    edge::Pair{Symbol, Symbol}
    field::Symbol
    index::Int
end
Setting(edge::Pair{Symbol, Symbol}, field::Symbol; index::Integer = 1) = Setting(edge, field, index)

# The measures and the units of the goals that the WebAssembly build knows (natively, any
# function of contents and any unit go through dynamic dispatch, in `_on_other`): the
# measures by their names, and the units by their names in BeerJSON.
const _MEASURES = (volume, gravity, original_gravity, carbonation, abv, abw, ibu, srm, mcu,
                   real_extract, apparent_attenuation, temperature, total_mass, grist, mash_ph,
                   residual_alkalinity)

const _TARGET_UNITS = (
    "ml" => u"mL", "l" => u"L", "tsp" => UnitfulBrewing.tsp, "tbsp" => UnitfulBrewing.tbsp,
    "floz" => UnitfulBrewing.floz, "cup" => UnitfulBrewing.cup, "pt" => UnitfulBrewing.pt,
    "qt" => UnitfulBrewing.qt, "gal" => UnitfulBrewing.gal, "bbl" => UnitfulBrewing.bbl,
    "ifloz" => UnitfulBrewing.ifloz, "ipt" => UnitfulBrewing.ipt, "iqt" => UnitfulBrewing.iqt,
    "igal" => UnitfulBrewing.igal, "ibbl" => UnitfulBrewing.ibbl,
    "mg" => u"mg", "g" => u"g", "kg" => u"kg", "lb" => u"lb", "oz" => u"oz",
    "C" => u"°C", "F" => u"°F",
    "sg" => UnitfulBrewing.sg, "plato" => UnitfulBrewing.°P, "brix" => UnitfulBrewing.Brix,
    "EBC" => UnitfulBrewing.EBC, "Lovi" => UnitfulBrewing.°L, "SRM" => UnitfulBrewing.SRM,
    "ppm" => u"ppm", "ppb" => u"ppb", "mg/l" => u"mg/L",
    "IBUs" => UnitfulBrewing.IBU,
    "vols" => UnitfulBrewing.volsCO2, "g/l" => u"g/L",
    "%" => u"percent")

"""
    Target(node, f, goal)
    node => f => goal
    Target(node, measure, value, unit)

The goal of [`solve!`](@ref) that `f(contents)` of the `node` (e.g. `gravity`, `volume`,
`ibu`, `carbonation`, or any function of [`Contents`](@ref)) equals `goal`, a number or a
quantity in any unit of the dimension of `f`, or of an equivalent one: specific gravity and
degrees Plato or Brix (by the gravity model of the brew), carbonation in volumes and in grams
per litre, concentrations in milligrams per litre and in parts per million. The measure can
also be given by its name (`:gravity`, `"ibu"`, ...), and the goal by its `value` and the
name of its `unit` in BeerJSON (`"sg"`, `"plato"`, `"brix"`, `"EBC"`, `"Lovi"`, `"SRM"`,
`"l"`, `"gal"`, `"vols"`, `"g/l"`, ..., or `""` for a plain number, with `"vols"` the
volumes of CO₂ of a carbonation), as a graphical application gives them, e.g.
`Target(:fermentor, "gravity", 12.5, "plato")`.

The measures by name are `volume`, `gravity`, `original_gravity`, `carbonation`, `abv`,
`abw`, `ibu`, `srm`, `mcu`, `real_extract`, `apparent_attenuation`, `temperature`,
`total_mass`, `grist`, `mash_ph` and `residual_alkalinity`: the ones the WebAssembly build
knows, with the units by name.
"""
struct Target{F}
    node::Symbol
    f::F
    goal::Union{Float64, Unitful.Quantity{Float64}}
    @inline Target{F}(node::Symbol, f::F, goal::Union{Float64, Unitful.Quantity{Float64}}) where {F} =
        new{F}(node, f, goal)
end
Target(node::Symbol, f, goal) = Target{typeof(f)}(node, f, _float_goal(goal))
Target(node::Symbol, measure::Union{Symbol, AbstractString}, goal) =
    _target_named(node, Symbol(measure), _float_goal(goal))
Target(node::Symbol, measure, value::Real, unit::AbstractString) =
    _target_with(node, measure, _goal_named(Float64(value), String(unit)))
@inline _target_with(node, m::Union{Symbol, AbstractString}, goal) = _target_named(node, Symbol(m), goal)
@inline _target_with(node, f, goal) = Target{typeof(f)}(node, f, goal)
Target(p::Pair{Symbol, <:Pair}) = Target(p.first, p.second.first, p.second.second)
Target(t::Target) = t

_float_goal(x::Real) = Float64(x)
_float_goal(x::Unitful.Quantity) = Float64(ustrip(x)) * unit(x)
_float_goal(::Any) = throw(ArgumentError("a target needs a number or a quantity"))

# the target of the measure `name`, resolved over the measures of BrewQuiver
@eval function _target_named(node::Symbol, name::Symbol, goal::Union{Float64, Unitful.Quantity{Float64}})
    @inline
    $([:(name === $(QuoteNode(nameof(m))) && return Target{$(typeof(m))}(node, $m, goal))
       for m in _MEASURES]...)
    _fail(() -> "the measures by name are " * join(map(m -> string(nameof(m)), _MEASURES), ", "))
end

# the goal `value` in the unit of the name `unit` in BeerJSON
@eval function _goal_named(value::Float64, unit::String)::Union{Float64, Unitful.Quantity{Float64}}
    unit == "" && return value
    $([:(unit == $n && return value * $u) for (n, u) in _TARGET_UNITS]...)
    _fail(() -> "the units by name are those of BeerJSON: " * join(map(first, _TARGET_UNITS), ", "))
end

#     _on_measure(f, m)
#
# `f(m)`, resolved over the measures of BrewQuiver (see src/closed.jl).
@eval function _on_measure(f, m)
    @inline
    $([:(m isa $(typeof(x)) && return f($x)) for x in _MEASURES]...)
    return _on_other(f, m)
end

# the value `v` of a measure in the unit of the `goal`, resolved over the units of the goals
# with the dimension of `v`, or an equivalent one
@generated function _in_goal(v::V, goal, models, node::Symbol) where {V}
    branches = Expr[]
    if V <: Unitful.Quantity
        for (_, u) in _TARGET_UNITS
            G = typeof(1.0 * u)
            if dimension(V) == dimension(u)
                push!(branches, :(goal isa $G && return uconvert($u, v)))
            elseif _equivalence(dimension(V), dimension(u)) !== nothing
                e = _equivalence(dimension(V), dimension(u))
                # the gravity model (an expression, `:(models.gravity)`) is resolved here and
                # not given to `uconvert`: it comes out of a `Models` behind its abstract type
                push!(branches, e isa Expr ?
                      :(goal isa $G && return _on_gravity(_ToUnit($u, v), models.gravity)) :
                      :(goal isa $G && return uconvert($u, v, $e)))
            end
        end
    end
    return quote
        $(Expr(:meta, :inline))
        goal isa Float64 && return float(v)
        $(branches...)
        return _on_other(_InGoal(v, models, node), goal)
    end
end
# (a function of the equivalence, for the closed set: the body of a generated function
# cannot hold a closure)
struct _ToUnit{U, V}
    u::U
    v::V
end
(f::_ToUnit)(eq) = uconvert(f.u, f.v, eq)

# (a function of the goal, for the closed set)
struct _InGoal{V, M}
    v::V
    models::M
    node::Symbol
end
(f::_InGoal)(goal) = _in_goal_generic(f.v, goal, f.models, f.node)

# (natively, for the other goals)
function _in_goal_generic(v, goal, models, node)
    goal isa Unitful.Quantity || return float(v)
    v isa Unitful.Quantity || _fail(() -> "the target of :$node gives $v, not a quantity like $goal")
    u = unit(goal)
    dimension(v) == dimension(goal) && return uconvert(u, v)
    e = _equivalence(dimension(v), dimension(goal))
    e isa Union{Expr, Nothing} || return uconvert(u, v, e)
    return _on_gravity(x -> uconvert(u, v, x), models.gravity)
end

# the equivalence between two dimensions of a measure and of its goal (an expression of the
# gravity model of the brew, for the sugar scales), or `nothing`
function _equivalence(a, b)
    co2, plato, density = dimension(UnitfulBrewing.volsCO2), dimension(UnitfulBrewing.°P), dimension(u"mg/L")
    pair(x, y) = (a == x && b == y) || (a == y && b == x)
    pair(co2, density) && return CarbonationDensity()
    pair(NoDims, plato) && return :(models.gravity)
    pair(NoDims, density) && return DensityConcentration()
    return nothing
end

# the value of the target, in the unit of its goal
@inline _measure(t::Target, res::BrewResult) =
    _on_measure(_Measured(res[t.node], t.goal, res.models, t.node), t.f)
# (the measure `f` of the contents `c` in the unit of the goal, for the closed set)
struct _Measured{M}
    c::Contents
    goal::Union{Float64, Unitful.Quantity{Float64}}
    models::M
    node::Symbol
end
(m::_Measured)(f) = _in_goal(f(m.c), m.goal, m.models, m.node)
@inline _number(x::Unitful.Quantity) = float(ustrip(x))
@inline _number(x::Real) = float(x)

# Handles on the parameters: their current value (a plain number) and how to set one.
# An amount is a factor on the lots as they were when solving started, with the transfers
# of masses or volumes leaving them.
struct _AmountHandle
    labels::Vector{Symbol}
    initial::Vector{Contents}
    arrows::Vector{Vector{Tuple{Symbol, Vector{AbstractArrow}}}}
end
# a setting is a numeric field of an arrow
struct _SettingHandle
    source::Symbol
    destination::Symbol
    index::Int
    field::Symbol
end
const _Handle = Union{_AmountHandle, _SettingHandle}

#     _on_parameter(f, p::AbstractParameter)
#
# `f(p)`, resolved over the parameters of BrewQuiver.
@inline function _on_parameter(f, p::AbstractParameter)
    p isa Amount && return f(p)
    p isa Setting && return f(p)
    return _on_other(f, p)
end

# the handle on `p`, with its value, whether it must stay positive and whether it is a
# fraction (between 0 and 1)
function _handle(p::Amount, q::Quiver)
    initial, arrows = Contents[], Vector{Tuple{Symbol, Vector{AbstractArrow}}}[]
    for l in p.labels
        haskey(q, l) || _fail(() -> "there is no node labelled :$l")
        _issource(q, l) || _fail(() -> ":$l is not a lot: an `Amount` scales lots")
        push!(initial, q[l].initial)
        out = Tuple{Symbol, Vector{AbstractArrow}}[]
        for d in successors(q, l)
            push!(out, (d, copy(q[l => d])))
        end
        push!(arrows, out)
    end
    return _AmountHandle(copy(p.labels), initial, arrows), 1.0, true, false
end

function _handle(p::Setting, q::Quiver)
    s, d = p.edge
    haskey(q.graph, s, d) || _fail(() -> "there is no arrow from :$s to :$d")
    as = q[s => d]
    1 ≤ p.index ≤ length(as) || _fail(() -> "there is no arrow $(p.index) from :$s to :$d")
    value, fraction = _on_arrow(a -> _setting_start(a, p.field), as[p.index])
    return _SettingHandle(s, d, p.index, p.field), value, value > 0, fraction
end

# the value of the field `field` of the arrow `a`, and whether it is a fraction
_setting_start(a, field::Symbol) =
    _on_field(v -> _start_value(v, a, field), a, field)
_start_value(v::Real, a, field) = (Float64(v), a isa Transfer && field === :amount)
_start_value(v::Unitful.Quantity, a, field) = (_number(v), false)
_start_value(v, a, field) =
    _fail(() -> "the field $field of $(nameof(typeof(a))) is $v, not a number to vary")

#     _on_field(f, a, field::Symbol)
#
# `f` of the field `field` of `a`, resolved over the fields of the type of `a`.
@generated function _on_field(f, a::T, field::Symbol) where {T}
    branches = [all(isconcretetype, Base.uniontypes(fieldtype(T, n))) ?
                :(field === $(QuoteNode(n)) && return f(getfield(a, $(QuoteNode(n))))) :
                :(field === $(QuoteNode(n)) && return _on_other(f, getfield(a, $(QuoteNode(n)))))
                for n in fieldnames(T)]
    return quote
        $(branches...)
        _no_field($(QuoteNode(nameof(T))), field)
    end
end

# `a` with the numeric field `field` set to `x`, in the unit it has
@generated function _with_field(a::T, field::Symbol, x::Float64) where {T}
    branches = Expr[]
    for n in fieldnames(T)
        F = fieldtype(T, n)
        members = Base.uniontypes(F)
        all(isconcretetype, members) && any(M -> M <: Union{Real, Unitful.Quantity}, members) || continue
        args = [m == n ? :(_like(getfield(a, $(QuoteNode(m))), x)) : :(getfield(a, $(QuoteNode(m))))
                for m in fieldnames(T)]
        push!(branches, :(field === $(QuoteNode(n)) && return $T($(args...))))
    end
    return quote
        $(branches...)
        _not_numeric($(QuoteNode(nameof(T))), field)
    end
end
_no_field(name::Symbol, field::Symbol) = _fail(() -> "$name has no field $field")
_not_numeric(name::Symbol, field::Symbol) = _fail(() -> "the field $field of $name is not a number to vary")
_like(::Real, x::Float64) = x
_like(v::Unitful.Quantity, x::Float64) = x * unit(v)
_like(v, x::Float64) = _fail(() -> "$v is not a number to vary")

_set!(h::_SettingHandle, q::Quiver, x::Float64) =
    (as = q.graph[h.source, h.destination];
     as[h.index] = _on_arrow(a -> _with_field(a, h.field, x), as[h.index]); nothing)

function _set!(h::_AmountHandle, q::Quiver, k::Float64)
    for i in eachindex(h.labels)
        l = h.labels[i]
        q[l] = k * h.initial[i]
        for (d, as) in h.arrows[i]
            scaled = AbstractArrow[]
            for a in as
                push!(scaled, a isa Transfer ? _scaled_transfer(a, k) : a)
            end
            q.graph[l, d] = scaled
        end
    end
    return nothing
end
function _scaled_transfer(a::Transfer, k::Float64)
    amount = a.amount
    amount isa LQ && return Transfer(k * amount, a.timing, a.duration)
    amount isa KgQ && return Transfer(k * amount, a.timing, a.duration)
    return a
end

# the value of a parameter in the quiver: the factor of an amount, or the field
_value(h::_AmountHandle, q::Quiver, x::Float64) = x
function _value(h::_SettingHandle, q::Quiver, x::Float64)
    value = Ref{Union{Float64, Unitful.Quantity{Float64}}}(x)
    _on_arrow(q[h.source => h.destination][h.index]) do a
        _on_field(v -> (value[] = _float_value(v); nothing), a, h.field)
        return nothing
    end
    return value[]
end
_float_value(v::Real) = Float64(v)
_float_value(v::Unitful.Quantity) = _float_goal(v)
_float_value(v) = _fail(() -> "$v is not a number")

"""
    Solution

The result of [`solve!`](@ref): whether it `converged`, the `iterations`, the values of the
`parameters` (the factor of an [`Amount`](@ref) on its lots as they were, the field of a
[`Setting`](@ref)) and of the `targets` reached, in the units of their goals, the `lots`
scaled by the amounts, and the brew `result` of the solved quiver.
"""
struct Solution
    converged::Bool
    iterations::Int
    parameters::Vector{Pair{AbstractParameter, Union{Float64, Unitful.Quantity{Float64}}}}
    targets::Vector{Pair{Target, Union{Float64, Unitful.Quantity{Float64}}}}
    lots::Dict{Symbol, Contents}
    result::BrewResult
end

"""
    solve!(q::Quiver, targets...; vary, models = (;), rtol = 1e-8, maxiter = 50) -> Solution

Changes the parameters `vary` (an [`AbstractParameter`](@ref) or a vector of them, as many as
the targets) of `q` so that its brew meets the `targets` (each a [`Target`](@ref), or
`node => f => goal`; or a vector of them), by Newton's method with a Jacobian by finite
differences, damped to keep amounts positive and fractions between 0 and 1. E.g. the grain
bill for an original gravity and the sparge water for a pre-boil volume:

```julia
solve!(q, :fermentor => gravity => 1.052u"sg", :kettle => volume => 28u"L";
       vary = [Amount(:pale, :crystal), Amount(:sparge_water)])
```

`q` is left with the solution, also when the solver does not converge (see the field
`converged` of the [`Solution`](@ref)).
"""
solve!(q::Quiver, targets...; kwargs...) = solve!(q, Target[Target(t) for t in targets]; kwargs...)

function solve!(q::Quiver, targets::AbstractVector; vary, models::NamedTuple = (;),
                rtol::Real = 1e-8, maxiter::Integer = 50)
    ts = Target[]
    for t in targets
        push!(ts, Target(t))
    end
    ps = AbstractParameter[]
    if vary isa AbstractParameter
        push!(ps, vary)
    else
        for p in vary
            push!(ps, p)
        end
    end
    return _solve!(q, ts, ps, models, Float64(rtol), Int(maxiter))
end

function _solve!(q::Quiver, ts::Vector{Target}, ps::Vector{AbstractParameter}, models::NamedTuple,
                 rtol::Float64, maxiter::Int)
    isempty(ts) && throw(ArgumentError("give the targets to solve for"))
    length(ps) == length(ts) || _fail(() ->
        "give as many parameters to vary ($(length(ps))) as targets ($(length(ts)))")
    hs, x = _Handle[], Float64[]
    positive, fraction = Bool[], Bool[]
    for p in ps
        h, v, pos, frac = _on_parameter(p -> _handle(p, q), p)
        push!(hs, h); push!(x, v); push!(positive, pos); push!(fraction, frac)
    end
    goals = Float64[]
    for t in ts
        goal::Union{Float64, Unitful.Quantity{Float64}} = t.goal
        push!(goals, _number(goal))
    end
    scale = [max(abs(g), 1e-12) for g in goals]
    r, res = _residuals(q, hs, x, ts, goals, scale, models)
    iterations, converged = 0, maximum(abs, r) ≤ rtol
    while !converged && iterations < maxiter
        iterations += 1
        # the Jacobian, by forward differences
        J = zeros(length(r), length(x))
        for j in eachindex(x)
            h = 1e-6 * max(abs(x[j]), 1e-3)
            xh = copy(x)
            xh[j] = fraction[j] && x[j] + h > 1 ? x[j] - h : x[j] + h
            rh, _ = _residuals(q, hs, xh, ts, goals, scale, models)
            for i in eachindex(r)
                J[i, j] = (rh[i] - r[i]) / (xh[j] - x[j])
            end
        end
        d = _linear_solve(J, r)
        d === nothing && break
        step = -d
        # damped: halve the step until it is admissible, brews and reduces the residuals
        λ, accepted = 1.0, false
        for _ in 1:30
            xn = x + λ * step
            if _admissible(xn, positive, fraction)
                trial = _try_residuals(q, hs, xn, ts, goals, scale, models)
                if trial !== nothing && sum(abs2, trial[1]) < sum(abs2, r)
                    x, (r, res), accepted = xn, trial, true
                    break
                end
            end
            λ /= 2
        end
        accepted || break
        converged = maximum(abs, r) ≤ rtol
    end
    r, res = _residuals(q, hs, x, ts, goals, scale, models)   # (q left at the last accepted point)
    values = Pair{AbstractParameter, Union{Float64, Unitful.Quantity{Float64}}}[]
    lots = Dict{Symbol, Contents}()
    for i in eachindex(ps)
        h = hs[i]
        push!(values, Pair{AbstractParameter, Union{Float64, Unitful.Quantity{Float64}}}(ps[i], _value(h, q, x[i])))
        if h isa _AmountHandle
            for l in h.labels
                lots[l] = q[l].initial
            end
        end
    end
    reached = Pair{Target, Union{Float64, Unitful.Quantity{Float64}}}[]
    for t in ts
        push!(reached, Pair{Target, Union{Float64, Unitful.Quantity{Float64}}}(t, _measure(t, res)))
    end
    return Solution(converged, iterations, values, reached, lots, res)
end

# the residuals of the targets for the parameters `x`, relative to the goals, and the brew
function _residuals(q, hs, x, ts, goals, scale, models)
    for i in eachindex(hs)
        h = hs[i]
        h isa _AmountHandle ? _set!(h, q, x[i]) : _set!(h::_SettingHandle, q, x[i])
    end
    res = brew(q; models)
    r = Float64[]
    for i in eachindex(ts)
        push!(r, (_number(_measure(ts[i], res)) - goals[i]) / scale[i])
    end
    return r, res
end
# (or nothing, if the quiver does not brew with them)
function _try_residuals(q, hs, x, ts, goals, scale, models)
    try
        return _residuals(q, hs, x, ts, goals, scale, models)
    catch e
        e isa ArgumentError || rethrow()
        return nothing
    end
end

_admissible(x, positive, fraction) =
    all(!positive[i] || x[i] > 0 for i in eachindex(x)) &&
    all(!fraction[i] || 0 ≤ x[i] ≤ 1 for i in eachindex(x))

# the solution of `J d = r` by Gaussian elimination with partial pivoting (in Julia, for the
# WebAssembly build), or nothing if `J` is singular
function _linear_solve(J::Matrix{Float64}, r::Vector{Float64})
    n = length(r)
    A, b = copy(J), copy(r)
    for k in 1:n
        p = k
        for i in k+1:n
            abs(A[i, k]) > abs(A[p, k]) && (p = i)
        end
        (A[p, k] == 0 || !isfinite(A[p, k])) && return nothing
        if p != k
            for j in 1:n
                A[k, j], A[p, j] = A[p, j], A[k, j]
            end
            b[k], b[p] = b[p], b[k]
        end
        for i in k+1:n
            m = A[i, k] / A[k, k]
            for j in k+1:n
                A[i, j] -= m * A[k, j]
            end
            b[i] -= m * b[k]
        end
    end
    d = zeros(n)
    for i in n:-1:1
        s = b[i]
        for j in i+1:n
            s -= A[i, j] * d[j]
        end
        d[i] = s / A[i, i]
    end
    return d
end

function Base.show(io::IO, ::MIME"text/plain", s::Solution)
    print(io, s.converged ? "Solution" : "Solution (not converged)", " in ", s.iterations,
          s.iterations == 1 ? " iteration" : " iterations")
    for (p, v) in s.parameters
        print(io, "\n  ", p isa Amount ? string("amount of ", join((":$l" for l in p.labels), ", ")) :
                  string(":", p.edge.first, " → :", p.edge.second, " ", p.field), ": ")
        if p isa Amount
            length(p.labels) == 1 ? print(io, s.lots[only(p.labels)]) :
                join(io, (string(":", l, " ", s.lots[l]) for l in sort(p.labels)), ", ")
        else
            print(io, v)
        end
    end
    for (t, v) in s.targets
        print(io, "\n  ", nameof(t.f), "(:", t.node, ") = ", v, " (goal ", t.goal, ")")
    end
end
