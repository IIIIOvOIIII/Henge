#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "../devices/pvg_surface_copyback.h"

static int fail(const char *message) {
    fprintf(stderr, "FAIL: %s\n", message);
    return 1;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) return fail("Metal device unavailable");

        const uint32_t width = 5, height = 3, bytes_per_pixel = 4;
        const NSUInteger alignment = [device minimumLinearTextureAlignmentForPixelFormat:MTLPixelFormatBGRA8Unorm];
        if (!alignment) return fail("Metal reported no linear-texture alignment");
        const uint64_t guest_row = alignment + bytes_per_pixel;
        const uint64_t first = alignment + bytes_per_pixel;
        const uint64_t alloc = guest_row * height;
        const uint64_t length = (first + alloc + 0x3fff) & ~0x3fffull;
        const size_t host_row = (size_t)((width * bytes_per_pixel + alignment - 1) / alignment * alignment);

        NSDictionary *plane = @{
            (__bridge id)kIOSurfacePlaneWidth: @(width),
            (__bridge id)kIOSurfacePlaneHeight: @(height),
            (__bridge id)kIOSurfacePlaneBytesPerElement: @(bytes_per_pixel),
            (__bridge id)kIOSurfacePlaneBytesPerRow: @(host_row),
            (__bridge id)kIOSurfacePlaneOffset: @0,
            (__bridge id)kIOSurfacePlaneSize: @(host_row * height)
        };
        NSDictionary *props = @{
            (__bridge id)kIOSurfaceWidth: @(width),
            (__bridge id)kIOSurfaceHeight: @(height),
            (__bridge id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'),
            (__bridge id)kIOSurfacePlaneInfo: @[plane]
        };
        IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
        if (!surface || IOSurfaceGetPlaneCount(surface) != 1) return fail("one-plane IOSurface creation");
        size_t actual_host_row = IOSurfaceGetBytesPerRowOfPlane(surface, 0);
        if (actual_host_row < width * bytes_per_pixel) return fail("IOSurface row is too short");

        HvPvgSurfaceCopyback plan;
        if (!hv_pvg_surface_copyback_plan(first, alloc, length, 0, guest_row, width, height, bytes_per_pixel, &plan))
            return fail("copyback plan rejected valid unaligned surface");
        if (guest_row % alignment == 0) return fail("fixture row unexpectedly aligned");

        id<MTLBuffer> guest = [device newBufferWithLength:(NSUInteger)length options:MTLResourceStorageModeShared];
        NSUInteger source_row = (width * bytes_per_pixel + 255) & ~255u;
        id<MTLBuffer> source = [device newBufferWithLength:source_row * height options:MTLResourceStorageModeShared];
        if (!guest || !source) return fail("Metal buffers");
        memset(guest.contents, 0xa5, (size_t)length);
        memset(source.contents, 0, source.length);

        if (IOSurfaceLock(surface, 0, NULL) != 0) return fail("IOSurface lock");
        for (uint32_t y = 0; y < height; y++)
            memcpy((uint8_t *)IOSurfaceGetBaseAddressOfPlane(surface, 0) + y * actual_host_row,
                   (uint8_t *)guest.contents + first + y * guest_row, width * bytes_per_pixel);
        IOSurfaceUnlock(surface, 0, NULL);

        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                                 width:width height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor iosurface:surface plane:0];
        if (!texture) return fail("Metal IOSurface texture");

        for (uint32_t y = 0; y < height; y++) {
            uint8_t *row = (uint8_t *)source.contents + y * source_row;
            for (uint32_t x = 0; x < width * bytes_per_pixel; x++) row[x] = (uint8_t)(x * 7 + y * 19 + 3);
        }
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLCommandBuffer> command = [queue commandBuffer];
        id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
        [blit copyFromBuffer:source sourceOffset:0 sourceBytesPerRow:source_row sourceBytesPerImage:source_row * height
                  sourceSize:MTLSizeMake(width, height, 1) toTexture:texture destinationSlice:0 destinationLevel:0
             destinationOrigin:MTLOriginMake(0, 0, 0)];
        if (!hv_pvg_encode_surface_copyback(blit, texture, guest, nil, &plan)) return fail("encode copyback");
        [blit endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return fail("Metal command completion");

        for (uint32_t y = 0; y < height; y++) {
            const uint8_t *got = (const uint8_t *)guest.contents + first + y * guest_row;
            const uint8_t *want = (const uint8_t *)source.contents + y * source_row;
            if (memcmp(got, want, width * bytes_per_pixel) != 0) return fail("guest copyback pixels");
            for (uint32_t x = width * bytes_per_pixel; x < guest_row; x++)
                if (got[x] != 0xa5) return fail("guest row padding changed");
        }
        printf("single-plane unaligned row: guest pixels read back and copyback passed (guest_row=%llu host_row=%zu)\n",
               (unsigned long long)guest_row, actual_host_row);
        CFRelease(surface);
    }
    return 0;
}
