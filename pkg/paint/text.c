// What text needs from C: fontconfig finds a face, HarfBuzz shapes with it, FreeType rasterises its
// glyphs. Everything else (fallback order, layout, caching, blending) is Blood.
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_MULTIPLE_MASTERS_H
#include FT_OUTLINE_H
#include FT_TRUETYPE_TABLES_H
#include <fontconfig/fontconfig.h>
#include <hb-ft.h>
#include <hb-ot.h>
#include <hb.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define MAX_FACES 64
#define MAX_AXES 16

struct face {
    char *file;
    int index;
    FT_Face ft;
    hb_font_t *hb;
    FT_MM_Var *axes;
};

static FT_Library library;
static struct face faces[MAX_FACES];
static int face_count;

// How a face is set up for a run. Mirrored by `Setup` in fonts.blood.
struct setup {
    int32_t face;
    float size;
    uint32_t weight;
    uint32_t fill;
};

struct glyph {
    uint32_t id;
    uint32_t cluster;
    float advance;
    float x;
    float y;
};

struct bitmap {
    int32_t left;
    int32_t top;
    uint32_t w;
    uint32_t h;
    // the size a color strike has, which the caller scales; 0 for coverage at the asked size
    float strike;
};

static struct face *get(int32_t id) { return id >= 0 && id < face_count ? &faces[id] : NULL; }

static int32_t open_face(const char *file, int index) {
    for (int i = 0; i < face_count; i++)
        if (faces[i].index == index && strcmp(faces[i].file, file) == 0) return i;
    if (face_count == MAX_FACES) return -1;
    struct face f = {.file = strdup(file), .index = index};
    if (!f.file) return -1;
    if (FT_New_Face(library, file, index, &f.ft)) {
        free(f.file);
        return -1;
    }
    hb_face_t *face = hb_ft_face_create_referenced(f.ft);
    f.hb = hb_font_create(face);
    hb_face_destroy(face);
    // advances straight from the font's tables: unhinted, and there for bitmap fonts too
    hb_ot_font_set_funcs(f.hb);
    if (FT_HAS_MULTIPLE_MASTERS(f.ft) && FT_Get_MM_Var(f.ft, &f.axes)) f.axes = NULL;
    faces[face_count] = f;
    return face_count++;
}

// The face fontconfig likes best for a family, or, given a character, the best one that has it.
// -1 when there's none.
int32_t ang_text_match(const uint8_t *family, size_t len, uint32_t weight, uint32_t italic, uint32_t ch) {
    if (!library && (FT_Init_FreeType(&library) || !FcInit())) return -1;
    char name[256];
    if (len >= sizeof name) return -1;
    memcpy(name, family, len);
    name[len] = 0;
    FcPattern *want = FcPatternCreate();
    if (!want) return -1;
    if (len) FcPatternAddString(want, FC_FAMILY, (const FcChar8 *)name);
    FcPatternAddDouble(want, FC_WEIGHT, FcWeightFromOpenTypeDouble(weight));
    FcPatternAddInteger(want, FC_SLANT, italic ? FC_SLANT_ITALIC : FC_SLANT_ROMAN);
    FcPatternAddBool(want, FC_SCALABLE, FcTrue);
    if (ch) {
        FcCharSet *set = FcCharSetCreate();
        FcCharSetAddChar(set, ch);
        FcPatternAddCharSet(want, FC_CHARSET, set);
        FcCharSetDestroy(set);
    }
    FcConfigSubstitute(NULL, want, FcMatchPattern);
    FcDefaultSubstitute(want);
    FcResult result;
    FcPattern *best = FcFontMatch(NULL, want, &result);
    FcPatternDestroy(want);
    if (!best) return -1;
    int32_t id = -1;
    FcChar8 *file;
    int index = 0;
    // the high half of the index names an instance of a variable font; axes are set per run instead
    if (FcPatternGetString(best, FC_FILE, 0, &file) == FcResultMatch) {
        FcPatternGetInteger(best, FC_INDEX, 0, &index);
        id = open_face((const char *)file, index & 0xffff);
    }
    FcPatternDestroy(best);
    return id;
}

uint32_t ang_text_has(int32_t id, uint32_t ch) {
    struct face *f = get(id);
    return f && FT_Get_Char_Index(f->ft, ch) != 0;
}

// The strike of a bitmap font to scale to `size`: the smallest one that's larger, or the largest.
static int strike_for(const struct face *f, float size) {
    int best = 0;
    for (int i = 1; i < f->ft->num_fixed_sizes; i++) {
        FT_Pos have = f->ft->available_sizes[best].y_ppem, next = f->ft->available_sizes[i].y_ppem;
        if (have < size * 64 ? next > have : next < have && next >= size * 64) best = i;
    }
    return best;
}

static struct face *prepare(const struct setup *s) {
    struct face *f = get(s->face);
    if (!f || !(s->size >= 1 && s->size <= 1024)) return NULL;
    float em = s->size;
    if (!FT_IS_SCALABLE(f->ft)) {
        if (f->ft->num_fixed_sizes == 0) return NULL;
        // as Qt does, the size asked for is that of the strike's line and not of its em
        const FT_Bitmap_Size *b = &f->ft->available_sizes[strike_for(f, s->size)];
        if (b->height > 0) em *= (float)b->y_ppem / 64 / b->height;
    }
    int size = (int)(em * 64);
    hb_font_set_scale(f->hb, size, size);
    if (f->axes) {
        FT_Fixed coords[MAX_AXES];
        hb_variation_t vars[MAX_AXES];
        FT_UInt n = f->axes->num_axis < MAX_AXES ? f->axes->num_axis : MAX_AXES;
        for (FT_UInt i = 0; i < n; i++) {
            FT_Var_Axis *a = &f->axes->axis[i];
            FT_Fixed v = a->def;
            if (a->tag == FT_MAKE_TAG('w', 'g', 'h', 't')) v = (FT_Fixed)s->weight * 65536;
            if (a->tag == FT_MAKE_TAG('F', 'I', 'L', 'L')) v = (FT_Fixed)s->fill * 65536;
            if (a->tag == FT_MAKE_TAG('o', 'p', 's', 'z')) v = (FT_Fixed)(s->size * 65536);
            coords[i] = v < a->minimum ? a->minimum : v > a->maximum ? a->maximum : v;
            vars[i] = (hb_variation_t){(hb_tag_t)a->tag, (float)coords[i] / 65536};
        }
        FT_Set_Var_Design_Coordinates(f->ft, n, coords);
        hb_font_set_variations(f->hb, vars, n);
    }
    return f;
}

// Ascent, descent (positive) and line gap at the size asked for.
int32_t ang_text_metrics(const struct setup *s, float *ascent, float *descent, float *gap) {
    struct face *f = prepare(s);
    if (!f) return -1;
    hb_font_extents_t e;
    if (!hb_font_get_h_extents(f->hb, &e)) return -1;
    *ascent = (float)e.ascender / 64;
    *descent = -(float)e.descender / 64;
    *gap = (float)e.line_gap / 64;
    return 0;
}

// Shapes `len` bytes of UTF-8 and returns how many glyphs that makes; at most `cap` are written.
int64_t ang_text_shape(const struct setup *s, const uint8_t *text, size_t len, struct glyph *out, size_t cap) {
    static hb_buffer_t *buffer;
    struct face *f = prepare(s);
    if (!f || len > 65536) return -1;
    if (!buffer) buffer = hb_buffer_create();
    hb_buffer_clear_contents(buffer);
    hb_buffer_add_utf8(buffer, (const char *)text, (int)len, 0, (int)len);
    hb_buffer_guess_segment_properties(buffer);
    hb_shape(f->hb, buffer, NULL, 0);
    unsigned n = 0;
    hb_glyph_info_t *info = hb_buffer_get_glyph_infos(buffer, &n);
    hb_glyph_position_t *pos = hb_buffer_get_glyph_positions(buffer, &n);
    for (unsigned i = 0; i < n && i < cap; i++)
        out[i] = (struct glyph){info[i].codepoint, info[i].cluster, (float)pos[i].x_advance / 64,
                                (float)pos[i].x_offset / 64, -(float)pos[i].y_offset / 64};
    return n;
}

// Rasterises a glyph turned clockwise by `angle` around its origin, which is (x, y) pixels right of and
// below the pixel grid: a coverage byte per pixel, or, for strikes (never turned or moved), premultiplied BGRA when `strike` is set. 0 when it's drawn, 1 when `out` is too small.
int32_t ang_text_raster(const struct setup *s, uint32_t glyph, float x, float y, float angle, struct bitmap *b, uint8_t *out, size_t cap) {
    struct face *f = prepare(s);
    *b = (struct bitmap){0};
    if (!f) return -1;
    if (FT_IS_SCALABLE(f->ft)) {
        if (FT_Set_Char_Size(f->ft, 0, (FT_F26Dot6)(s->size * 64), 72, 72)) return -1;
    } else {
        int best = strike_for(f, s->size);
        if (FT_Select_Size(f->ft, best)) return -1;
        const FT_Bitmap_Size *size = &f->ft->available_sizes[best];
        b->strike = size->height > 0 ? size->height : (float)size->y_ppem / 64;
    }
    if (FT_Load_Glyph(f->ft, glyph, FT_LOAD_NO_HINTING | FT_LOAD_COLOR)) return -1;
    FT_GlyphSlot slot = f->ft->glyph;
    if (slot->format == FT_GLYPH_FORMAT_OUTLINE) {
        // y grows upwards here
        FT_Fixed c = (FT_Fixed)lroundf(cosf(angle) * 65536), n = (FT_Fixed)lroundf(sinf(angle) * 65536);
        FT_Matrix turn = {.xx = c, .xy = n, .yx = -n, .yy = c};
        if (angle != 0) FT_Outline_Transform(&slot->outline, &turn);
        FT_Outline_Translate(&slot->outline, (FT_Pos)lroundf(x * 64), -(FT_Pos)lroundf(y * 64));
    }
    if (FT_Render_Glyph(slot, FT_RENDER_MODE_NORMAL)) return -1;
    FT_Bitmap *m = &slot->bitmap;
    unsigned bytes = m->pixel_mode == FT_PIXEL_MODE_BGRA ? 4 : m->pixel_mode == FT_PIXEL_MODE_GRAY ? 1 : 0;
    if (bytes == 0 && m->rows) return -1;
    // layered color outlines come out at the size asked for
    if (bytes == 4 && b->strike == 0) b->strike = s->size;
    if (bytes == 1) b->strike = 0;
    b->left = slot->bitmap_left;
    b->top = slot->bitmap_top;
    b->w = m->width;
    b->h = m->rows;
    size_t row = (size_t)m->width * bytes;
    if (row * m->rows > cap) return 1;
    for (unsigned y = 0; y < m->rows; y++) memcpy(out + y * row, m->buffer + (ptrdiff_t)y * m->pitch, row);
    return 0;
}
