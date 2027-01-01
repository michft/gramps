// SPDX-License-Identifier: GPL-2.0-or-later
import MetalKit

@main
struct MetalTests {
    @MainActor static func main() {
        guard let gpu = ChartGPU.shared else {
            precondition(MTLCreateSystemDefaultDevice() == nil, "Metal pipeline creation failed")
            NSLog("No Metal device. Skipping GPU checks.")
            return
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: 64, height: 64, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = gpu.device.makeTexture(descriptor: descriptor)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        let box = ChartPrimitive(CGRect(x: 2, y: 2, width: 16, height: 16),
                                 color: .init(1,0,0,1), radius: 6)
        let arc = ChartPrimitive(CGRect(x: 20, y: 20, width: 40, height: 40),
                                 color: .init(0,1,0,1), sector: .init(0,.pi,0,0),
                                 polar: .init(40,40,8,20))
        let command = gpu.render(Array(repeating: box, count: 64) + [arc],
                                 transform: .init(0,0,1,0), viewport: .init(width: 64, height: 64), pass: pass)!
        command.commit()
        command.waitUntilCompleted()
        precondition(command.status == .completed)
        var pixels = [UInt32](repeating: 0, count: 4096)
        texture.getBytes(&pixels, bytesPerRow: 256, from: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0)
        precondition(pixels[10 * 64 + 10] == 0xffff0000)
        precondition(pixels[54 * 64 + 40] == 0xff00ff00)
        precondition(pixels[26 * 64 + 40] == 0 && pixels[40 * 64 + 40] == 0)
        NSLog("Metal chart checks passed on %@", gpu.device.name)
    }
}
