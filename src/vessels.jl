# Equipment: the vessels of a quiver, whose properties the arrows leaving their nodes take
# when they do not give their own (see `equip!`).

const RateQ = Union{typeof(1.0u"L/hr"), typeof(1.0u"hr^-1")}

"""
    Vessel(; name = "", capacity = nothing, dead_space = nothing, absorption = nothing,
           hop_absorption = nothing, evaporation = nothing, drain_rate = nothing)

The equipment of a vessel: its `capacity`, its `dead_space` (the liquid left behind when it
is drained: the dead space under a false bottom, the trub of a kettle, the yeast cake of a
fermentor), the grain `absorption` per mass of grain (a mash or lauter tun), the
`hop_absorption` per mass of hops (a kettle, a fermentor with dry hops), the
`evaporation` rate of a boil (a volume, or a fraction of the volume, per time) and the
`drain_rate` (a volume per time). Attach it to the nodes of a vessel with
[`equip!`](@ref); what is not given is left to the arrows or their defaults.
"""
struct Vessel
    name::String
    capacity::Union{Nothing, LQ}
    dead_space::Union{Nothing, LQ}
    absorption::Union{Nothing, typeof(1.0u"L/kg")}
    hop_absorption::Union{Nothing, typeof(1.0u"L/kg")}
    evaporation::Union{Nothing, RateQ}
    drain_rate::Union{Nothing, typeof(1.0u"L/minute")}
end

Vessel(; name::AbstractString = "", capacity = nothing, dead_space = nothing,
       absorption = nothing, hop_absorption = nothing, evaporation = nothing, drain_rate = nothing) =
    Vessel(name, _maybe(x -> uconvert(u"L", float(x)), capacity),
           _maybe(x -> uconvert(u"L", float(x)), dead_space),
           _maybe(x -> uconvert(u"L/kg", float(x)), absorption),
           _maybe(x -> uconvert(u"L/kg", float(x)), hop_absorption), _maybe(_rate, evaporation),
           _maybe(x -> uconvert(u"L/minute", float(x)), drain_rate))

# a copy of `v` with its evaporation rate, or its dead space, replaced (field by field, as
# the WebAssembly build has no `Dict{Symbol, Any}` of the fields of a vessel)
_with_evaporation(v::Vessel, evaporation::Union{Nothing, RateQ}) =
    Vessel(v.name, v.capacity, v.dead_space, v.absorption, v.hop_absorption, evaporation,
           v.drain_rate)
_with_dead_space(v::Vessel, dead_space::Union{Nothing, LQ}) =
    Vessel(v.name, v.capacity, dead_space, v.absorption, v.hop_absorption, v.evaporation,
           v.drain_rate)

# the arrow `a` leaving a node of the vessel `v`, with what it does not give taken from `v`
_resolve(a::AbstractArrow, ::Nothing) = a
function _resolve(a::AbstractArrow, v::Vessel)
    a isa Drain && return _resolve(a, v)
    a isa Boil && return _resolve(a, v)
    return a
end
_resolve(d::Drain, v::Vessel) = Drain(something(d.absorption, v.absorption, Some(nothing)),
                                      something(d.retain, v.dead_space, Some(nothing)),
                                      d.duration,
                                      something(d.hop_absorption, v.hop_absorption, Some(nothing)))
_resolve(b::Boil, v::Vessel) = Boil(b.time, something(b.evaporation, v.evaporation, Some(nothing)),
                                    b.stand, b.stand_temperature)
