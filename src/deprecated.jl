# Deprecated names, kept for a while

"""
    write_beerjson(args...; kwargs...)

Deprecated: use [`writejson`](@ref).
"""
function write_beerjson(args...; kwargs...)
    Base.depwarn("`write_beerjson` is deprecated, use `writejson`", :write_beerjson)
    return BJ.writejson(args...; kwargs...)
end

# `Liquor` and `Portion` were renamed `Liquid` and `Addition`: "liquor" is the
# brewing water for brewers, and BeerJSON calls an ingredient added to a recipe an addition
Base.@deprecate_binding Liquor Liquid
Base.@deprecate_binding Portion Addition
@deprecate liquor(x) liquid(x)

function Base.getproperty(c::Contents, s::Symbol)
    if s === :liquor
        Base.depwarn("the field `liquor` of `Contents` is now `liquid`", :liquor)
        return getfield(c, :liquid)
    end
    return getfield(c, s)
end

# a liquid stores its heat, from which its temperature is derived
function Base.getproperty(l::Liquid, s::Symbol)
    if s === :temperature
        Base.depwarn("a `Liquid` has no field `temperature`, its temperature is " *
                     "`temperature(liquid)`, derived from its `heat`", :temperature)
        return temperature(l)
    end
    return getfield(l, s)
end
