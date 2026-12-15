// PDF pages as PNG for engine/plugins/office-kit-ios, the iOS stand-in for the
// LibreOffice service behind office_render: CoreGraphics opens the document and
// draws one page, ImageIO encodes it.
//
// `pdfInfo(data)` resolves with every page's displayed size in points, after its
// crop box and rotation: [width1, height1, width2, height2, ...]. A page
// CoreGraphics cannot read reports 0 x 0.
// `pdfPage(data, page, width, height)` resolves with the one-based page drawn
// onto white in sRGB at exactly width x height pixels, as PNG bytes.
// Both reject with "invalid" when the bytes do not open as a PDF and "locked"
// when the PDF needs a password.
#include "pdf.h"
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  napi_async_work work;
  napi_deferred deferred;
  napi_ref buffer;  // keeps the caller's bytes alive under `input`, which does not copy them
  CFDataRef input;
  int page;  // 0 for pdfInfo
  int width, height;
  double *sizes;
  size_t count;
  void *output;
  size_t size;
  const char *error;
} pdf_task;

static CGPDFDocumentRef open_document(CFDataRef input, const char **error) {
  CGDataProviderRef provider = CGDataProviderCreateWithCFData(input);
  CGPDFDocumentRef document = provider ? CGPDFDocumentCreateWithProvider(provider) : NULL;
  if (provider) CGDataProviderRelease(provider);
  if (document == NULL) {
    *error = "invalid";
    return NULL;
  }
  // Many PDFs are encrypted only to carry permissions, with an empty user password.
  if (!CGPDFDocumentIsUnlocked(document) && !CGPDFDocumentUnlockWithPassword(document, "")) {
    CGPDFDocumentRelease(document);
    *error = "locked";
    return NULL;
  }
  return document;
}

// /Rotate is a multiple of 90, clockwise; anything else is ignored, as viewers do.
static int rotation(CGPDFPageRef page) {
  int angle = ((CGPDFPageGetRotationAngle(page) % 360) + 360) % 360;
  return angle % 90 == 0 ? angle : 0;
}

static void info_execute(pdf_task *t, CGPDFDocumentRef document) {
  t->count = CGPDFDocumentGetNumberOfPages(document);
  t->sizes = calloc(t->count ? t->count * 2 : 1, sizeof(double));
  if (t->sizes == NULL) {
    t->error = "out of memory";
    return;
  }
  for (size_t i = 0; i < t->count; i++) {
    CGPDFPageRef page = CGPDFDocumentGetPage(document, i + 1);
    if (page == NULL) continue;
    CGRect box = CGRectStandardize(CGPDFPageGetBoxRect(page, kCGPDFCropBox));
    int turned = rotation(page) % 180 != 0;
    t->sizes[i * 2] = turned ? box.size.height : box.size.width;
    t->sizes[i * 2 + 1] = turned ? box.size.width : box.size.height;
  }
}

// Maps the page's crop box, turned by its rotation, onto the whole bitmap.
static CGAffineTransform placement(CGRect box, int angle, int width, int height) {
  double x = box.origin.x, y = box.origin.y, w = box.size.width, h = box.size.height;
  CGAffineTransform turn;
  switch (angle) {
    case 90: turn = CGAffineTransformMake(0, -1, 1, 0, -y, w + x); break;
    case 180: turn = CGAffineTransformMake(-1, 0, 0, -1, w + x, h + y); break;
    case 270: turn = CGAffineTransformMake(0, 1, -1, 0, h + y, -x); break;
    default: turn = CGAffineTransformMake(1, 0, 0, 1, -x, -y); break;
  }
  int turned = angle % 180 != 0;
  double shown_w = turned ? h : w, shown_h = turned ? w : h;
  return CGAffineTransformConcat(turn, CGAffineTransformMakeScale(width / shown_w, height / shown_h));
}

static void write_png(pdf_task *t, CGContextRef context) {
  CGImageRef image = CGBitmapContextCreateImage(context);
  CFMutableDataRef data = CFDataCreateMutable(NULL, 0);
  CGImageDestinationRef destination = CGImageDestinationCreateWithData(data, CFSTR("public.png"), 1, NULL);
  if (image != NULL && destination != NULL) {
    CGImageDestinationAddImage(destination, image, NULL);
    if (CGImageDestinationFinalize(destination)) {
      t->size = (size_t)CFDataGetLength(data);
      t->output = malloc(t->size);
      if (t->output != NULL) memcpy(t->output, CFDataGetBytePtr(data), t->size);
    }
  }
  if (t->output == NULL) t->error = "could not encode the page";
  if (destination != NULL) CFRelease(destination);
  if (image != NULL) CGImageRelease(image);
  CFRelease(data);
}

static void page_execute(pdf_task *t, CGPDFDocumentRef document) {
  CGPDFPageRef page = t->page <= (int)CGPDFDocumentGetNumberOfPages(document) ? CGPDFDocumentGetPage(document, (size_t)t->page) : NULL;
  CGRect box = page ? CGRectStandardize(CGPDFPageGetBoxRect(page, kCGPDFCropBox)) : CGRectNull;
  if (page == NULL || CGRectIsNull(box) || box.size.width <= 0 || box.size.height <= 0) {
    t->error = "the page cannot be read";
    return;
  }
  CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef context = CGBitmapContextCreate(NULL, (size_t)t->width, (size_t)t->height, 8, 0, srgb, kCGImageAlphaNoneSkipLast);
  CGColorSpaceRelease(srgb);
  if (context == NULL) {
    t->error = "could not allocate the page";
    return;
  }
  CGContextSetRGBFillColor(context, 1, 1, 1, 1);
  CGContextFillRect(context, CGRectMake(0, 0, t->width, t->height));
  CGContextConcatCTM(context, placement(box, rotation(page), t->width, t->height));
  CGContextClipToRect(context, box);
  CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
  CGContextDrawPDFPage(context, page);
  write_png(t, context);
  CGContextRelease(context);
}

static void execute(napi_env env, void *data) {
  pdf_task *t = data;
  CGPDFDocumentRef document = open_document(t->input, &t->error);
  if (document == NULL) return;
  if (t->page == 0) info_execute(t, document);
  else page_execute(t, document);
  CGPDFDocumentRelease(document);
}

static void complete(napi_env env, napi_status status, void *data) {
  pdf_task *t = data;
  napi_value value = NULL;
  int ok = t->error == NULL && status == napi_ok;
  if (ok && t->page == 0) {
    ok = napi_create_array_with_length(env, t->count * 2, &value) == napi_ok;
    for (size_t i = 0; ok && i < t->count * 2; i++) {
      napi_value number;
      ok = napi_create_double(env, t->sizes[i], &number) == napi_ok &&
           napi_set_element(env, value, (uint32_t)i, number) == napi_ok;
    }
  } else if (ok) {
    ok = napi_create_buffer_copy(env, t->size, t->output, NULL, &value) == napi_ok;
  }
  if (ok) {
    napi_resolve_deferred(env, t->deferred, value);
  } else {
    napi_value message;
    napi_create_string_utf8(env, t->error ? t->error : "pdf task failed", NAPI_AUTO_LENGTH, &message);
    napi_create_error(env, NULL, message, &value);
    napi_reject_deferred(env, t->deferred, value);
  }
  napi_delete_async_work(env, t->work);
  CFRelease(t->input);
  napi_delete_reference(env, t->buffer);
  free(t->sizes);
  free(t->output);
  free(t);
}

static napi_value queue(napi_env env, pdf_task *t, napi_value buffer) {
  void *bytes;
  size_t length;
  napi_value promise, name;
  napi_get_buffer_info(env, buffer, &bytes, &length);
  // A PDF can be tens of megabytes and is opened once per page: borrow it instead of copying.
  napi_create_reference(env, buffer, 1, &t->buffer);
  t->input = CFDataCreateWithBytesNoCopy(NULL, bytes, (CFIndex)length, kCFAllocatorNull);
  napi_create_promise(env, &t->deferred, &promise);
  napi_create_string_utf8(env, "dsh_image_pdf", NAPI_AUTO_LENGTH, &name);
  napi_create_async_work(env, NULL, name, execute, complete, t, &t->work);
  napi_queue_async_work(env, t->work);
  return promise;
}

static int is_buffer(napi_env env, napi_value value) {
  bool result = false;
  return napi_is_buffer(env, value, &result) == napi_ok && result;
}

napi_value dsh_pdf_info(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  pdf_task *t = argc == 1 && is_buffer(env, argv[0]) ? calloc(1, sizeof *t) : NULL;
  if (t == NULL) {
    napi_throw_type_error(env, NULL, "pdfInfo(data)");
    return NULL;
  }
  return queue(env, t, argv[0]);
}

napi_value dsh_pdf_page(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  pdf_task *t = argc == 4 && is_buffer(env, argv[0]) ? calloc(1, sizeof *t) : NULL;
  if (t == NULL || napi_get_value_int32(env, argv[1], &t->page) != napi_ok ||
      napi_get_value_int32(env, argv[2], &t->width) != napi_ok || napi_get_value_int32(env, argv[3], &t->height) != napi_ok ||
      t->page < 1 || t->width < 1 || t->height < 1) {
    free(t);
    napi_throw_type_error(env, NULL, "pdfPage(data, page, width, height)");
    return NULL;
  }
  return queue(env, t, argv[0]);
}
