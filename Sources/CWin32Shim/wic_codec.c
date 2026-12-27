#include "cwin32shim.h"

#ifdef _WIN32

#ifndef COBJMACROS
#define COBJMACROS
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>
#include <objbase.h>
#include <wincodec.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void tx_set_err(char *buf, size_t len, const char *msg) {
    if (buf && len > 0) {
        snprintf(buf, len, "%s", msg ? msg : "WIC error");
    }
}

static int tx_wic_create_factory(IWICImagingFactory **out_factory, int *out_should_uninit) {
    *out_factory = NULL;
    *out_should_uninit = 0;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (SUCCEEDED(hr)) {
        *out_should_uninit = 1;
    } else if (hr != RPC_E_CHANGED_MODE) {
        return 0;
    }
    hr = CoCreateInstance(
        &CLSID_WICImagingFactory,
        NULL,
        CLSCTX_INPROC_SERVER,
        &IID_IWICImagingFactory,
        (void **)out_factory
    );
    if (FAILED(hr) || !*out_factory) {
        if (*out_should_uninit) {
            CoUninitialize();
            *out_should_uninit = 0;
        }
        return 0;
    }
    return 1;
}

static int tx_wic_format_has_alpha(const WICPixelFormatGUID *fmt) {
    return IsEqualGUID(fmt, &GUID_WICPixelFormat32bppBGRA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat32bppPBGRA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat32bppRGBA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat32bppPRGBA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat64bppRGBA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat64bppBGRA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat64bppPRGBA)
        || IsEqualGUID(fmt, &GUID_WICPixelFormat64bppPBGRA);
}

int32_t tx_win_wic_probe(
    const uint8_t *data,
    size_t size,
    int32_t *out_width,
    int32_t *out_height,
    int32_t *out_has_alpha
) {
    if (out_width) *out_width = 0;
    if (out_height) *out_height = 0;
    if (out_has_alpha) *out_has_alpha = 0;
    if (!data || size == 0 || size > 64 * 1024 * 1024) return -1;

    IWICImagingFactory *factory = NULL;
    int should_uninit = 0;
    if (!tx_wic_create_factory(&factory, &should_uninit)) return -1;

    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    int32_t rc = -1;

    if (SUCCEEDED(IWICImagingFactory_CreateStream(factory, &stream)) &&
        SUCCEEDED(IWICStream_InitializeFromMemory(stream, (WICInProcPointer)data, (DWORD)size)) &&
        SUCCEEDED(IWICImagingFactory_CreateDecoderFromStream(
            factory, (IStream *)stream, NULL, WICDecodeMetadataCacheOnDemand, &decoder)) &&
        SUCCEEDED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame))) {
        UINT w = 0, h = 0;
        if (SUCCEEDED(IWICBitmapFrameDecode_GetSize(frame, &w, &h)) && w > 0 && h > 0) {
            if (out_width) *out_width = (int32_t)w;
            if (out_height) *out_height = (int32_t)h;
            WICPixelFormatGUID pf;
            if (out_has_alpha && SUCCEEDED(IWICBitmapFrameDecode_GetPixelFormat(frame, &pf))) {
                *out_has_alpha = tx_wic_format_has_alpha(&pf);
            }
            rc = 0;
        }
    }

    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (stream) IWICStream_Release(stream);
    IWICImagingFactory_Release(factory);
    if (should_uninit) CoUninitialize();
    return rc;
}

int32_t tx_win_wic_convert(
    const uint8_t *data,
    size_t size,
    int32_t max_pixel_size,
    int32_t output_png,
    double jpeg_quality,
    uint8_t **out_bytes,
    size_t *out_size,
    char *err_buf,
    size_t err_len
) {
    if (out_bytes) *out_bytes = NULL;
    if (out_size) *out_size = 0;
    if (err_buf && err_len > 0) err_buf[0] = '\0';
    if (!data || size == 0 || size > 64 * 1024 * 1024 || !out_bytes || !out_size) {
        tx_set_err(err_buf, err_len, "invalid image input");
        return -1;
    }

    IWICImagingFactory *factory = NULL;
    int should_uninit = 0;
    if (!tx_wic_create_factory(&factory, &should_uninit)) {
        tx_set_err(err_buf, err_len, "WIC factory unavailable");
        return -1;
    }

    IWICStream *in_stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICMetadataQueryReader *meta_reader = NULL;
    IWICBitmapFlipRotator *rotator = NULL;
    IWICBitmapScaler *scaler = NULL;
    IWICFormatConverter *converter = NULL;
    IWICFormatConverter *expanded = NULL;
    IWICColorContext *profiles[16] = {0};
    IWICColorContext *srgb = NULL;
    IWICColorTransform *transform = NULL;
    IStream *mem_stream = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *enc_frame = NULL;
    IPropertyBag2 *props = NULL;
    uint8_t *pixels = NULL;
    int32_t rc = -1;

    if (FAILED(IWICImagingFactory_CreateStream(factory, &in_stream)) ||
        FAILED(IWICStream_InitializeFromMemory(in_stream, (WICInProcPointer)data, (DWORD)size)) ||
        FAILED(IWICImagingFactory_CreateDecoderFromStream(
            factory, (IStream *)in_stream, NULL, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame))) {
        tx_set_err(err_buf, err_len, "WIC could not decode image");
        goto cleanup;
    }

    UINT src_w = 0, src_h = 0;
    if (FAILED(IWICBitmapFrameDecode_GetSize(frame, &src_w, &src_h)) || src_w == 0 || src_h == 0) {
        tx_set_err(err_buf, err_len, "invalid image dimensions");
        goto cleanup;
    }
    if (src_w > 32768 || src_h > 32768 || (uint64_t)src_w * (uint64_t)src_h > 100000000ULL) {
        tx_set_err(err_buf, err_len, "image dimensions exceed limit");
        rc = -2;
        goto cleanup;
    }

    IWICBitmapSource *source = (IWICBitmapSource *)frame;

    /* EXIF-Orientierung (Tag 274) vor dem Metadaten-Strip in Pixel anwenden,
     * damit Hochkant-Cover nach der Umwandlung aufrecht stehen bleiben. */
    if (SUCCEEDED(IWICBitmapFrameDecode_GetMetadataQueryReader(frame, &meta_reader)) && meta_reader) {
        PROPVARIANT pv;
        PropVariantInit(&pv);
        HRESULT hr_ori = IWICMetadataQueryReader_GetMetadataByName(meta_reader, L"/app1/ifd/{ushort=274}", &pv);
        if (FAILED(hr_ori)) {
            PropVariantClear(&pv);
            hr_ori = IWICMetadataQueryReader_GetMetadataByName(meta_reader, L"/ifd/{ushort=274}", &pv);
        }
        USHORT orientation = 1;
        if (SUCCEEDED(hr_ori) && pv.vt == VT_UI2) {
            orientation = pv.uiVal;
        }
        PropVariantClear(&pv);

        WICBitmapTransformOptions xform = WICBitmapTransformRotate0;
        switch (orientation) {
            case 2: xform = WICBitmapTransformFlipHorizontal; break;
            case 3: xform = WICBitmapTransformRotate180; break;
            case 4: xform = WICBitmapTransformFlipVertical; break;
            case 5: xform = (WICBitmapTransformOptions)(WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal); break;
            case 6: xform = WICBitmapTransformRotate90; break;
            case 7: xform = (WICBitmapTransformOptions)(WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal); break;
            case 8: xform = WICBitmapTransformRotate270; break;
            default: break;
        }
        if (xform != WICBitmapTransformRotate0) {
            if (FAILED(IWICImagingFactory_CreateBitmapFlipRotator(factory, &rotator)) ||
                FAILED(IWICBitmapFlipRotator_Initialize(rotator, source, xform))) {
                tx_set_err(err_buf, err_len, "WIC orientation transform failed");
                goto cleanup;
            }
            source = (IWICBitmapSource *)rotator;
            if (FAILED(IWICBitmapSource_GetSize(source, &src_w, &src_h)) || src_w == 0 || src_h == 0) {
                tx_set_err(err_buf, err_len, "invalid rotated image dimensions");
                goto cleanup;
            }
        }
    }

    UINT dst_w = src_w;
    UINT dst_h = src_h;

    if (max_pixel_size > 0 && ((int32_t)src_w > max_pixel_size || (int32_t)src_h > max_pixel_size)) {
        if (src_w >= src_h) {
            dst_w = (UINT)max_pixel_size;
            dst_h = (UINT)((double)src_h * ((double)max_pixel_size / (double)src_w) + 0.5);
        } else {
            dst_h = (UINT)max_pixel_size;
            dst_w = (UINT)((double)src_w * ((double)max_pixel_size / (double)src_h) + 0.5);
        }
        if (dst_w == 0) dst_w = 1;
        if (dst_h == 0) dst_h = 1;

        if (FAILED(IWICImagingFactory_CreateBitmapScaler(factory, &scaler)) ||
            FAILED(IWICBitmapScaler_Initialize(scaler, source, dst_w, dst_h, WICBitmapInterpolationModeFant))) {
            tx_set_err(err_buf, err_len, "WIC scaling failed");
            goto cleanup;
        }
        source = (IWICBitmapSource *)scaler;
    }

    /* Das Pixelformat allein sagt nichts über den Farbraum aus. Eingebettete
     * ICC-Profile vor dem Entfernen der Metadaten nach sRGB umrechnen. */
    UINT count = 0;
    HRESULT profile_hr = IWICBitmapFrameDecode_GetColorContexts(frame, 0, NULL, &count);
    if (profile_hr == WINCODEC_ERR_UNSUPPORTEDOPERATION || (SUCCEEDED(profile_hr) && !count)) {
        profile_hr = IWICBitmapDecoder_GetColorContexts(decoder, 0, NULL, &count);
    }
    if (profile_hr != WINCODEC_ERR_UNSUPPORTEDOPERATION && (FAILED(profile_hr) || count > 16)) {
        tx_set_err(err_buf, err_len, "WIC color profile query failed");
        goto cleanup;
    }
    if (SUCCEEDED(profile_hr) && count) {
        UINT actual = 0;
        for (UINT i = 0; i < count; ++i) {
            if (FAILED(IWICImagingFactory_CreateColorContext(factory, &profiles[i]))) {
                tx_set_err(err_buf, err_len, "WIC color context allocation failed");
                goto cleanup;
            }
        }
        profile_hr = IWICBitmapFrameDecode_GetColorContexts(frame, count, profiles, &actual);
        if (profile_hr == WINCODEC_ERR_UNSUPPORTEDOPERATION || (SUCCEEDED(profile_hr) && !actual)) {
            profile_hr = IWICBitmapDecoder_GetColorContexts(decoder, count, profiles, &actual);
        }
        if (FAILED(profile_hr) || actual > count || !actual) {
            tx_set_err(err_buf, err_len, "WIC color profile read failed");
            goto cleanup;
        }
        for (UINT i = 0; i < actual; ++i) {
            WICColorContextType type;
            if (FAILED(IWICColorContext_GetType(profiles[i], &type)) || type != WICColorContextProfile) continue;
            /* WIC kann Palettenindizes nicht direkt farbtransformieren.
             * CMYK und andere nicht indizierte Quellformate bleiben erhalten. */
            WICPixelFormatGUID fmt;
            if (SUCCEEDED(IWICBitmapSource_GetPixelFormat(source, &fmt)) &&
                (IsEqualGUID(&fmt, &GUID_WICPixelFormat1bppIndexed) ||
                 IsEqualGUID(&fmt, &GUID_WICPixelFormat2bppIndexed) ||
                 IsEqualGUID(&fmt, &GUID_WICPixelFormat4bppIndexed) ||
                 IsEqualGUID(&fmt, &GUID_WICPixelFormat8bppIndexed))) {
                if (FAILED(IWICImagingFactory_CreateFormatConverter(factory, &expanded)) ||
                    FAILED(IWICFormatConverter_Initialize(expanded, source, &GUID_WICPixelFormat32bppBGRA,
                        WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom))) {
                    tx_set_err(err_buf, err_len, "WIC palette expansion failed");
                    goto cleanup;
                }
                source = (IWICBitmapSource *)expanded;
            }
            if (FAILED(IWICImagingFactory_CreateColorContext(factory, &srgb)) ||
                FAILED(IWICColorContext_InitializeFromExifColorSpace(srgb, 1)) ||
                FAILED(IWICImagingFactory_CreateColorTransformer(factory, &transform)) ||
                FAILED(IWICColorTransform_Initialize(transform, source, profiles[i], srgb, &GUID_WICPixelFormat32bppBGRA))) {
                tx_set_err(err_buf, err_len, "WIC profile conversion to sRGB failed");
                goto cleanup;
            }
            source = (IWICBitmapSource *)transform;
            break;
        }
    }

    /* Auch unprofilierte Bilder einheitlich als BGRA ausgeben. */
    if (FAILED(IWICImagingFactory_CreateFormatConverter(factory, &converter)) ||
        FAILED(IWICFormatConverter_Initialize(
            converter, source, &GUID_WICPixelFormat32bppBGRA,
            WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom))) {
        tx_set_err(err_buf, err_len, "WIC color conversion failed");
        goto cleanup;
    }

    size_t stride_bgra = (size_t)dst_w * 4;
    size_t buf_size = stride_bgra * (size_t)dst_h;
    pixels = (uint8_t *)malloc(buf_size);
    if (!pixels) {
        tx_set_err(err_buf, err_len, "out of memory");
        goto cleanup;
    }
    if (FAILED(IWICFormatConverter_CopyPixels(converter, NULL, (UINT)stride_bgra, (UINT)buf_size, pixels))) {
        tx_set_err(err_buf, err_len, "WIC pixel read failed");
        goto cleanup;
    }

    if (FAILED(CreateStreamOnHGlobal(NULL, TRUE, &mem_stream))) {
        tx_set_err(err_buf, err_len, "output stream allocation failed");
        goto cleanup;
    }

    const GUID *container = output_png ? &GUID_ContainerFormatPng : &GUID_ContainerFormatJpeg;
    if (FAILED(IWICImagingFactory_CreateEncoder(factory, container, NULL, &encoder)) ||
        FAILED(IWICBitmapEncoder_Initialize(encoder, mem_stream, WICBitmapEncoderNoCache)) ||
        FAILED(IWICBitmapEncoder_CreateNewFrame(encoder, &enc_frame, &props))) {
        tx_set_err(err_buf, err_len, "WIC encoder initialization failed");
        goto cleanup;
    }

    if (!output_png && props) {
        double q = jpeg_quality < 0.0 ? 0.0 : (jpeg_quality > 1.0 ? 1.0 : jpeg_quality);
        PROPBAG2 opt;
        memset(&opt, 0, sizeof(opt));
        opt.pstrName = L"ImageQuality";
        VARIANT var;
        VariantInit(&var);
        var.vt = VT_R4;
        var.fltVal = (FLOAT)q;
        (void)IPropertyBag2_Write(props, 1, &opt, &var);
    }

    if (FAILED(IWICBitmapFrameEncode_Initialize(enc_frame, props)) ||
        FAILED(IWICBitmapFrameEncode_SetSize(enc_frame, dst_w, dst_h))) {
        tx_set_err(err_buf, err_len, "WIC frame setup failed");
        goto cleanup;
    }

    if (output_png) {
        WICPixelFormatGUID out_fmt = GUID_WICPixelFormat32bppBGRA;
        if (FAILED(IWICBitmapFrameEncode_SetPixelFormat(enc_frame, &out_fmt)) ||
            FAILED(IWICBitmapFrameEncode_WritePixels(enc_frame, dst_h, (UINT)stride_bgra, (UINT)buf_size, pixels))) {
            tx_set_err(err_buf, err_len, "WIC PNG encode failed");
            goto cleanup;
        }
    } else {
        /* Transparenz fuer JPEG auf Weiss abflachen (identisch zu macOS ImageIO). */
        size_t stride_bgr = ((size_t)dst_w * 3 + 3) & ~(size_t)3;
        size_t bgr_size = stride_bgr * (size_t)dst_h;
        uint8_t *bgr = (uint8_t *)malloc(bgr_size);
        if (!bgr) {
            tx_set_err(err_buf, err_len, "out of memory");
            goto cleanup;
        }
        for (UINT y = 0; y < dst_h; ++y) {
            const uint8_t *src_row = pixels + (size_t)y * stride_bgra;
            uint8_t *dst_row = bgr + (size_t)y * stride_bgr;
            for (UINT x = 0; x < dst_w; ++x) {
                uint32_t b = src_row[x * 4 + 0];
                uint32_t g = src_row[x * 4 + 1];
                uint32_t r = src_row[x * 4 + 2];
                uint32_t a = src_row[x * 4 + 3];
                uint32_t inv = 255 - a;
                dst_row[x * 3 + 0] = (uint8_t)((b * a + 255 * inv + 127) / 255);
                dst_row[x * 3 + 1] = (uint8_t)((g * a + 255 * inv + 127) / 255);
                dst_row[x * 3 + 2] = (uint8_t)((r * a + 255 * inv + 127) / 255);
            }
        }
        WICPixelFormatGUID out_fmt = GUID_WICPixelFormat24bppBGR;
        HRESULT fmt_hr = IWICBitmapFrameEncode_SetPixelFormat(enc_frame, &out_fmt);
        HRESULT wr_hr = SUCCEEDED(fmt_hr)
            ? IWICBitmapFrameEncode_WritePixels(enc_frame, dst_h, (UINT)stride_bgr, (UINT)bgr_size, bgr)
            : fmt_hr;
        free(bgr);
        if (FAILED(wr_hr)) {
            tx_set_err(err_buf, err_len, "WIC JPEG encode failed");
            goto cleanup;
        }
    }

    if (FAILED(IWICBitmapFrameEncode_Commit(enc_frame)) ||
        FAILED(IWICBitmapEncoder_Commit(encoder))) {
        tx_set_err(err_buf, err_len, "WIC commit failed");
        goto cleanup;
    }

    STATSTG stat;
    memset(&stat, 0, sizeof(stat));
    if (FAILED(IStream_Stat(mem_stream, &stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart == 0) {
        tx_set_err(err_buf, err_len, "WIC produced empty output");
        goto cleanup;
    }
    size_t final_len = (size_t)stat.cbSize.QuadPart;
    HGLOBAL hglobal = NULL;
    if (FAILED(GetHGlobalFromStream(mem_stream, &hglobal)) || !hglobal) {
        tx_set_err(err_buf, err_len, "WIC output buffer unavailable");
        goto cleanup;
    }
    void *locked = GlobalLock(hglobal);
    if (!locked) {
        tx_set_err(err_buf, err_len, "WIC output lock failed");
        goto cleanup;
    }
    uint8_t *copy = (uint8_t *)malloc(final_len);
    if (!copy) {
        GlobalUnlock(hglobal);
        tx_set_err(err_buf, err_len, "out of memory");
        goto cleanup;
    }
    memcpy(copy, locked, final_len);
    GlobalUnlock(hglobal);

    *out_bytes = copy;
    *out_size = final_len;
    rc = 0;

cleanup:
    free(pixels);
    if (props) IPropertyBag2_Release(props);
    if (enc_frame) IWICBitmapFrameEncode_Release(enc_frame);
    if (encoder) IWICBitmapEncoder_Release(encoder);
    if (mem_stream) IStream_Release(mem_stream);
    if (converter) IWICFormatConverter_Release(converter);
    if (transform) IWICColorTransform_Release(transform);
    if (expanded) IWICFormatConverter_Release(expanded);
    if (srgb) IWICColorContext_Release(srgb);
    for (UINT i = 0; i < 16; ++i) {
        if (profiles[i]) IWICColorContext_Release(profiles[i]);
    }
    if (scaler) IWICBitmapScaler_Release(scaler);
    if (rotator) IWICBitmapFlipRotator_Release(rotator);
    if (meta_reader) IWICMetadataQueryReader_Release(meta_reader);
    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (in_stream) IWICStream_Release(in_stream);
    IWICImagingFactory_Release(factory);
    if (should_uninit) CoUninitialize();
    return rc;
}

void tx_win_free(void *ptr) {
    free(ptr);
}

#endif /* _WIN32 */
