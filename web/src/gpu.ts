export class RaijinWebGPU {
  private device: GPUDevice | null = null;
  private context: GPUCanvasContext | null = null;
  private pipeline: GPURenderPipeline | null = null;
  private texture: GPUTexture | null = null;
  private bindGroup: GPUBindGroup | null = null;
  private sampler: GPUSampler | null = null;
  private width = 960;
  private height = 540;

  async init(canvas: HTMLCanvasElement, profile: '540p' | '720p'): Promise<boolean> {
    if (!('gpu' in navigator)) return false;
    const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
    if (!adapter) return false;
    this.device = await adapter.requestDevice();
    this.context = canvas.getContext('webgpu');
    if (!this.context) return false;

    const format = navigator.gpu.getPreferredCanvasFormat();
    this.context.configure({ device: this.device, format, alphaMode: 'opaque' });
    this.sampler = this.device.createSampler({ magFilter: 'linear', minFilter: 'linear' });

    const shader = this.device.createShaderModule({
      code: `
        struct VSOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };
        @vertex fn vs(@builtin(vertex_index) i: u32) -> VSOut {
          var p = array<vec2f, 3>(vec2f(-1.0, -1.0), vec2f(3.0, -1.0), vec2f(-1.0, 3.0));
          var out: VSOut;
          out.pos = vec4f(p[i], 0.0, 1.0);
          out.uv = vec2f((p[i].x + 1.0) * 0.5, 1.0 - (p[i].y + 1.0) * 0.5);
          return out;
        }
        @group(0) @binding(0) var samp: sampler;
        @group(0) @binding(1) var tex: texture_2d<f32>;
        @fragment fn fs(in: VSOut) -> @location(0) vec4f {
          return textureSample(tex, samp, in.uv);
        }
      `,
    });

    this.pipeline = this.device.createRenderPipeline({
      layout: 'auto',
      vertex: { module: shader, entryPoint: 'vs' },
      fragment: { module: shader, entryPoint: 'fs', targets: [{ format }] },
      primitive: { topology: 'triangle-list' },
    });

    this.resize(canvas, profile);
    return true;
  }

  resize(canvas: HTMLCanvasElement, profile: '540p' | '720p') {
    this.width = profile === '540p' ? 960 : 1280;
    this.height = profile === '540p' ? 540 : 720;
    canvas.width = this.width;
    canvas.height = this.height;
    if (!this.device || !this.pipeline || !this.sampler) return;
    this.texture?.destroy();
    this.texture = this.device.createTexture({
      size: [this.width, this.height],
      format: 'rgba8unorm',
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
    });
    this.bindGroup = this.device.createBindGroup({
      layout: this.pipeline.getBindGroupLayout(0),
      entries: [
        { binding: 0, resource: this.sampler },
        { binding: 1, resource: this.texture.createView() },
      ],
    });
  }

  present(rgbaView: Uint8Array) {
    if (!this.device || !this.context || !this.pipeline || !this.texture || !this.bindGroup) return;
    this.device.queue.writeTexture(
      { texture: this.texture },
      rgbaView,
      { bytesPerRow: this.width * 4 },
      [this.width, this.height]
    );
    const enc = this.device.createCommandEncoder();
    const pass = enc.beginRenderPass({
      colorAttachments: [{
        view: this.context.getCurrentTexture().createView(),
        loadOp: 'clear', storeOp: 'store',
        clearValue: { r: 0.04, g: 0.04, b: 0.05, a: 1 },
      }],
    });
    pass.setPipeline(this.pipeline);
    pass.setBindGroup(0, this.bindGroup);
    pass.draw(3);
    pass.end();
    this.device.queue.submit([enc.finish()]);
  }
}
