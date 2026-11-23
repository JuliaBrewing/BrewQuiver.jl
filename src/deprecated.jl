# Deprecated names, kept for a while

"""
    write_beerjson(args...; kwargs...)

Deprecated: use [`writejson`](@ref).
"""
function write_beerjson(args...; kwargs...)
    Base.depwarn("`write_beerjson` is deprecated, use `writejson`", :write_beerjson)
    return BJ.writejson(args...; kwargs...)
end

# `Liquor` and `Portion` were renamed `Liquid` and `Addition` (version 0.0.15): "liquor" is the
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
