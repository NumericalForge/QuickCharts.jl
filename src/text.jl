# This file is part of the QuickCharts.jl package. It is licensed under the MIT License.

# Cache is required to avoid repeated font-discovery lookups.
const _resolved_font_family_cache = Dict{String, String}()

# Ordered fallback candidates for font-family resolution.
const _font_fallback_candidates = [
    "NewComputerModern",
    "NewComputerModern Regular",
    "Times New Roman",
    "DejaVu Serif",
    "Liberation Serif",
    "Noto Serif",
    "Cambria",
    "Palatino Linotype",
    "Georgia",
    "serif",
    "sans-serif",
]

function _font_family_from_name(name::AbstractString)
    isempty(name) && return nothing
    font = FreeTypeAbstraction.findfont(name)
    font === nothing && return nothing
    return font.family_name
end

function resolve_font_family(name::AbstractString)
    key = String(name)
    haskey(_resolved_font_family_cache, key) && return _resolved_font_family_cache[key]

    # First, attempt the requested family.
    family = _font_family_from_name(key)

    # Then try known fallbacks.
    if family === nothing
        for candidate in _font_fallback_candidates
            family = _font_family_from_name(candidate)
            family !== nothing && break
        end
    end

    # Last resort: let Cairo/Pango attempt generic families.
    family = something(family, "serif")
    _resolved_font_family_cache[key] = family

    return family
end

# Backward-compatible alias used across plotting files.
get_font(name::AbstractString) = resolve_font_family(name)


# Cairo image surfaces use device-pixel hinting by default, which can make text
# extents depend on the resolution of the surface used for measurement. Layout
# geometry is expressed in points, so canonical measurement contexts must use
# unhinted metrics. Cairo.jl does not currently wrap these font-option calls.
const _CAIRO_HINT_METRICS_OFF = Int32(1)

function _disable_font_hint_metrics!(cc::CairoContext)
    options = ccall((:cairo_font_options_create, Cairo.libcairo), Ptr{Cvoid}, ())
    options == C_NULL && throw(QuickChartsException("Could not create Cairo font options"))

    try
        ccall(
            (:cairo_font_options_set_hint_metrics, Cairo.libcairo),
            Cvoid,
            (Ptr{Cvoid}, Int32),
            options,
            _CAIRO_HINT_METRICS_OFF,
        )
        ccall(
            (:cairo_set_font_options, Cairo.libcairo),
            Cvoid,
            (Ptr{Cvoid}, Ptr{Cvoid}),
            cc.ptr,
            options,
        )
    finally
        ccall((:cairo_font_options_destroy, Cairo.libcairo), Cvoid, (Ptr{Cvoid},), options)
    end

    return cc
end


function _current_font_family(cc::CairoContext)
    font_face = ccall((:cairo_get_font_face, Cairo.libcairo), Ptr{Cvoid}, (Ptr{Cvoid},), cc.ptr)
    font_family = ccall((:cairo_toy_font_face_get_family, Cairo.libcairo), Cstring, (Ptr{Cvoid},), font_face)
    family = unsafe_string(font_family)
    return isempty(family) ? resolve_font_family("serif") : family
end

function _text_anchor_shift(layout::TypesetLayout, halign::AbstractString, valign::AbstractString)
    rw = halign == "center" ? 0.5 : halign == "right" ? 1.0 : 0.0
    rh = valign == "center" ? 0.5 : valign == "top" ? 1.0 : 0.0

    dx = -rw * layout.width
    dy = -((1 - rh) * layout.max_y + rh * layout.min_y)
    return dx, dy
end

"""
    getsize(cc::CairoContext, str::AbstractString, fontsize::Float64)
    getsize(str::AbstractString, fontsize::Float64)

Measure rendered text and return `(width, height)` in points.

The first method uses the current font family from `cc`; the second creates a
temporary Cairo context using QuickCharts' default font fallback. Text is parsed
with the same math-aware typesetting engine used for chart labels, titles, and
annotations.
"""
function getsize(cc::CairoContext, str::AbstractString, fontsize::Float64)
    font = _current_font_family(cc)
    layout = layout_typeset(cc, str, fontsize, font=font)
    return layout.width, layout.height
end

function _measurement_context(font::AbstractString, fontsize::Real; disable_hint_metrics::Bool=false)
    surf = CairoImageSurface(4, 4, Cairo.FORMAT_ARGB32)
    cc = CairoContext(surf)
    disable_hint_metrics && _disable_font_hint_metrics!(cc)
    select_font_face(cc, resolve_font_family(font), Cairo.FONT_SLANT_NORMAL, Cairo.FONT_WEIGHT_NORMAL)
    set_font_size(cc, fontsize)
    return cc
end

function getsize(str::AbstractString, fontsize::Float64)
    return getsize(_measurement_context("serif", fontsize), str, fontsize)
end

function draw_text(cc::CairoContext, x, y, str::AbstractString; halign="center", valign="center", angle=0)
    Cairo.save(cc)

    font = _current_font_family(cc)
    fmatrix = get_font_matrix(cc)
    fontsize = norm([fmatrix.xx, fmatrix.xy])

    layout = layout_typeset(cc, str, fontsize, font=font)
    dx, dy = _text_anchor_shift(layout, halign, valign)

    Cairo.translate(cc, x, y)
    Cairo.rotate(cc, -angle * pi / 180)
    Cairo.translate(cc, dx, dy)

    draw_typeset_layout!(cc, layout, font=font)

    set_font_size(cc, fontsize)
    Cairo.restore(cc)
end
