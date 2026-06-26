package main

import "core:bytes"
import "core:fmt"
import img "core:image"
import "core:image/png"
import "core:math"
import "core:math/linalg"
import "core:mem"
import sdl "vendor:sdl3"

Runtime_Texture :: struct {
	width:  int,
	height: int,
	pixels: []u8,
}

Vertex :: struct {
	pos: [3]f32,
	uv:  [2]f32,
}

VERT_SPIRV :: #load("../shaders/vertex.spv")
FRAG_SPIRV :: #load("../shaders/fragment.spv")
PNG_DATA :: #load("../texture/texture.png") or_else []u8{}

CUBE_VERTICES := [24]Vertex {
	{{-0.5, -0.5, 0.5}, {0.0, 1.0}},
	{{0.5, -0.5, 0.5}, {1.0, 1.0}},
	{{0.5, 0.5, 0.5}, {1.0, 0.0}},
	{{-0.5, 0.5, 0.5}, {0.0, 0.0}},
	{{-0.5, -0.5, -0.5}, {1.0, 1.0}},
	{{-0.5, 0.5, -0.5}, {1.0, 0.0}},
	{{0.5, 0.5, -0.5}, {0.0, 0.0}},
	{{0.5, -0.5, -0.5}, {0.0, 1.0}},
	{{-0.5, 0.5, -0.5}, {0.0, 1.0}},
	{{-0.5, 0.5, 0.5}, {0.0, 0.0}},
	{{0.5, 0.5, 0.5}, {1.0, 0.0}},
	{{0.5, 0.5, -0.5}, {1.0, 1.0}},
	{{-0.5, -0.5, -0.5}, {1.0, 1.0}},
	{{0.5, -0.5, -0.5}, {0.0, 1.0}},
	{{0.5, -0.5, 0.5}, {0.0, 0.0}},
	{{-0.5, -0.5, 0.5}, {1.0, 0.0}},
	{{0.5, -0.5, -0.5}, {1.0, 1.0}},
	{{0.5, 0.5, -0.5}, {1.0, 0.0}},
	{{0.5, 0.5, 0.5}, {0.0, 0.0}},
	{{0.5, -0.5, 0.5}, {0.0, 1.0}},
	{{-0.5, -0.5, -0.5}, {0.0, 1.0}},
	{{-0.5, -0.5, 0.5}, {0.0, 0.0}},
	{{-0.5, 0.5, 0.5}, {1.0, 0.0}},
	{{-0.5, 0.5, -0.5}, {1.0, 1.0}},
}

CUBE_INDICES := [36]u16 {
	0,
	1,
	2,
	2,
	3,
	0,
	4,
	5,
	6,
	6,
	7,
	4,
	8,
	9,
	10,
	10,
	11,
	8,
	12,
	13,
	14,
	14,
	15,
	12,
	16,
	17,
	18,
	18,
	19,
	16,
	20,
	21,
	22,
	22,
	23,
	20,
}

load_or_gen_texture :: proc() -> Runtime_Texture {
	if len(PNG_DATA) > 0 {
		img_data, err := png.load_from_bytes(PNG_DATA)

		if err == nil {
			defer img.destroy(img_data)

			raw_pixels := bytes.buffer_to_bytes(&img_data.pixels)
			pixels_copy := make([]u8, len(raw_pixels))

			copy(pixels_copy, raw_pixels)

			return Runtime_Texture {
				width = img_data.width,
				height = img_data.height,
				pixels = pixels_copy,
			}
		} else {
			fmt.eprintfln("You fucked up in decoding png: %v", err)
		}
	}

	// Fallback
	fmt.println("U don't have png file. Use checkboard..")

	w, h := 64, 64
	pixels := make([]u8, w * h * 4)

	for y in 0 ..< h {
		for x in 0 ..< w {
			idx := (y * w + x) * 4

			color: u8 = 255 if ((x / 8) + (y / 8)) % 2 == 0 else 50

			pixels[idx + 0] = color // R
			pixels[idx + 1] = color / 2 // G
			pixels[idx + 2] = 200 - color // B
			pixels[idx + 3] = 255 // A
		}
	}

	return Runtime_Texture{width = w, height = h, pixels = pixels}
}

main :: proc() {
	if !sdl.Init({.VIDEO}) {
		fmt.eprintfln("Error init SDL: %s", sdl.GetError())

		return
	}

	defer sdl.Quit()

	window := sdl.CreateWindow("Hermes", 800, 600, {.HIGH_PIXEL_DENSITY})

	if window == nil {
		fmt.eprintfln("Error creating window: %s", sdl.GetError())

		return
	}

	defer sdl.DestroyWindow(window)

	gpu := sdl.CreateGPUDevice({.SPIRV}, true, nil)

	if gpu == nil {
		fmt.eprintfln(
			"SDL3_gpu not support or u don't have Vulkan SDK installed: %s",
			sdl.GetError(),
		)

		return
	}

	defer sdl.DestroyGPUDevice(gpu)

	if !sdl.ClaimWindowForGPUDevice(gpu, window) {
		fmt.eprintfln("Cannot claim window to GPU: %s", sdl.GetError())

		return
	}

	if !sdl.SetGPUSwapchainParameters(gpu, window, .SDR, .VSYNC) {
		fmt.eprintfln("Cannot set parameters swapchain: %s", sdl.GetError())

		return
	}

	// Z-buffer
	depth_texture := sdl.CreateGPUTexture(
		gpu,
		{
			type = .D2,
			format = .D16_UNORM,
			usage = {.DEPTH_STENCIL_TARGET},
			width = 800,
			height = 600,
			layer_count_or_depth = 1,
			num_levels = 1,
		},
	)

	if depth_texture == nil {
		fmt.eprintfln("Cannot create depth texture: %s", sdl.GetError())

		return
	}

	defer sdl.ReleaseGPUTexture(gpu, depth_texture)

	vert_shader := sdl.CreateGPUShader(
		gpu,
		{
			code_size = len(VERT_SPIRV),
			code = raw_data(VERT_SPIRV),
			entrypoint = "main",
			format = {.SPIRV},
			stage = .VERTEX,
			num_uniform_buffers = 1,
		},
	)

	frag_shader := sdl.CreateGPUShader(
		gpu,
		{
			code_size = len(FRAG_SPIRV),
			code = raw_data(FRAG_SPIRV),
			entrypoint = "main",
			format = {.SPIRV},
			stage = .FRAGMENT,
			num_samplers = 1,
		},
	)

	if vert_shader == nil || frag_shader == nil {
		fmt.eprintfln("Cannot load shaders: %s", sdl.GetError())

		return
	}

	defer sdl.ReleaseGPUShader(gpu, vert_shader)
	defer sdl.ReleaseGPUShader(gpu, frag_shader)

	// Unpack from memory
	tex_data := load_or_gen_texture()
	defer delete(tex_data.pixels)

	texture := sdl.CreateGPUTexture(
		gpu,
		{
			type = .D2,
			format = .R8G8B8A8_UNORM,
			usage = {.SAMPLER},
			width = u32(tex_data.width),
			height = u32(tex_data.height),
			layer_count_or_depth = 1,
			num_levels = 1,
		},
	)

	defer sdl.ReleaseGPUTexture(gpu, texture)

	tex_transfer_buf := sdl.CreateGPUTransferBuffer(
		gpu,
		{usage = .UPLOAD, size = u32(len(tex_data.pixels))},
	)

	// Copy pixels in buffer
	mapped_tex_ptr := sdl.MapGPUTransferBuffer(gpu, tex_transfer_buf, false)

	mem.copy(mapped_tex_ptr, &tex_data.pixels[0], len(tex_data.pixels))

	sdl.UnmapGPUTransferBuffer(gpu, tex_transfer_buf)

	cmd_buf := sdl.AcquireGPUCommandBuffer(gpu)
	copy_pass := sdl.BeginGPUCopyPass(cmd_buf)

	sdl.UploadToGPUTexture(
		copy_pass,
		{transfer_buffer = tex_transfer_buf, offset = 0},
		{texture = texture, w = u32(tex_data.width), h = u32(tex_data.height), d = 1},
		false,
	)

	sdl.EndGPUCopyPass(copy_pass)

	if !sdl.SubmitGPUCommandBuffer(cmd_buf) {
		fmt.eprintfln("Cannot send command buffer: %s", sdl.GetError())
	}

	sdl.ReleaseGPUTransferBuffer(gpu, tex_transfer_buf)

	vertex_buffer := sdl.CreateGPUBuffer(gpu, {usage = {.VERTEX}, size = size_of(CUBE_VERTICES)})

	index_buffer := sdl.CreateGPUBuffer(gpu, {usage = {.INDEX}, size = size_of(CUBE_INDICES)})

	defer sdl.ReleaseGPUBuffer(gpu, vertex_buffer)
	defer sdl.ReleaseGPUBuffer(gpu, index_buffer)

	// Load geometry cube via `Transfer` buffer on GPU
	v_transfer := sdl.CreateGPUTransferBuffer(
		gpu,
		{usage = .UPLOAD, size = size_of(CUBE_VERTICES)},
	)

	i_transfer := sdl.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = size_of(CUBE_INDICES)})

	mem.copy(
		sdl.MapGPUTransferBuffer(gpu, v_transfer, false),
		&CUBE_VERTICES[0],
		size_of(CUBE_VERTICES),
	)

	mem.copy(
		sdl.MapGPUTransferBuffer(gpu, i_transfer, false),
		&CUBE_INDICES[0],
		size_of(CUBE_INDICES),
	)

	sdl.UnmapGPUTransferBuffer(gpu, v_transfer)
	sdl.UnmapGPUTransferBuffer(gpu, i_transfer)

	cmd_buf = sdl.AcquireGPUCommandBuffer(gpu)
	copy_pass = sdl.BeginGPUCopyPass(cmd_buf)

	sdl.UploadToGPUBuffer(
		copy_pass,
		{transfer_buffer = v_transfer},
		{buffer = vertex_buffer, size = size_of(CUBE_VERTICES)},
		false,
	)

	sdl.UploadToGPUBuffer(
		copy_pass,
		{transfer_buffer = i_transfer},
		{buffer = index_buffer, size = size_of(CUBE_INDICES)},
		false,
	)

	sdl.EndGPUCopyPass(copy_pass)

	if !sdl.SubmitGPUCommandBuffer(cmd_buf) {
		fmt.eprintfln("Cannot send command buffer: %s", sdl.GetError())
	}

	sdl.ReleaseGPUTransferBuffer(gpu, v_transfer)
	sdl.ReleaseGPUTransferBuffer(gpu, i_transfer)

	sampler := sdl.CreateGPUSampler(
		gpu,
		{
			min_filter = .LINEAR,
			mag_filter = .LINEAR,
			mipmap_mode = .LINEAR,
			address_mode_u = .REPEAT,
			address_mode_v = .REPEAT,
		},
	)

	defer sdl.ReleaseGPUSampler(gpu, sampler)

	vertex_buffer_desc := [1]sdl.GPUVertexBufferDescription {
		{slot = 0, pitch = u32(size_of(Vertex)), input_rate = .VERTEX, instance_step_rate = 0},
	}

	vertex_attr := [2]sdl.GPUVertexAttribute {
		{
			location    = 0, // pos vec3 in layout(location = 0)
			buffer_slot = 0,
			format      = .FLOAT3,
			offset      = u32(offset_of(Vertex, pos)),
		},
		{
			location    = 1, // tex coord vec2 in layout(location = 1)
			buffer_slot = 0,
			format      = .FLOAT2,
			offset      = u32(offset_of(Vertex, uv)),
		},
	}

	color_target_desc := [1]sdl.GPUColorTargetDescription {
		{
			format = sdl.GetGPUSwapchainTextureFormat(gpu, window),
			blend_state = {enable_blend = false},
		},
	}

	pipeline := sdl.CreateGPUGraphicsPipeline(
		gpu,
		{
			vertex_shader = vert_shader,
			fragment_shader = frag_shader,
			primitive_type = .TRIANGLELIST,
			vertex_input_state = {
				vertex_buffer_descriptions = &vertex_buffer_desc[0],
				num_vertex_buffers = 1,
				vertex_attributes = &vertex_attr[0],
				num_vertex_attributes = 2,
			},
			depth_stencil_state = {
				enable_depth_test = true,
				enable_depth_write = true,
				compare_op = .LESS_OR_EQUAL,
			},
			target_info = {
				color_target_descriptions = &color_target_desc[0],
				num_color_targets = 1,
				has_depth_stencil_target = true,
				depth_stencil_format = .D16_UNORM,
			},
		},
	)

	if pipeline == nil {
		fmt.eprintfln("Cannot create graphics pipeline: %s", sdl.GetError())

		return
	}

	defer sdl.ReleaseGPUGraphicsPipeline(gpu, pipeline)

	angle: f32 = 0.0

	running := true

	event: sdl.Event

	for running {
		for sdl.PollEvent(&event) {
			if event.type == .QUIT {
				running = false
			}
		}

		angle += 0.01

		proj := linalg.matrix4_perspective_f32(45.0 * (math.PI / 180.0), 800.0 / 600.0, 0.1, 100.0)
		view := linalg.matrix4_look_at_f32({0, 0, 2.5}, {0, 0, 0}, {0, 1, 0})
		model := linalg.matrix4_from_yaw_pitch_roll_f32(angle, angle * 0.5, 0.0)
		mvp := proj * view * model

		cmd_buf = sdl.AcquireGPUCommandBuffer(gpu)

		if cmd_buf == nil {
			continue
		}

		swapchain_texture: ^sdl.GPUTexture

		if !sdl.WaitAndAcquireGPUSwapchainTexture(cmd_buf, window, &swapchain_texture, nil, nil) {
			// TODO: Maybe need properly handle that
			_ = sdl.CancelGPUCommandBuffer(cmd_buf)

			continue
		}

		if swapchain_texture != nil {
			color_target_info := sdl.GPUColorTargetInfo {
				texture     = swapchain_texture,
				clear_color = {0.13, 0.13, 0.18, 1.0},
				load_op     = .CLEAR,
				store_op    = .STORE,
			}

			depth_target_info := sdl.GPUDepthStencilTargetInfo {
				texture          = depth_texture,
				clear_depth      = 1.0,
				load_op          = .CLEAR,
				store_op         = .DONT_CARE, // no need save buffer after frame
				stencil_load_op  = .DONT_CARE,
				stencil_store_op = .DONT_CARE,
			}

			render_pass := sdl.BeginGPURenderPass(
				cmd_buf,
				&color_target_info,
				1,
				&depth_target_info,
			)

			sdl.BindGPUGraphicsPipeline(render_pass, pipeline)

			v_binding := sdl.GPUBufferBinding {
				buffer = vertex_buffer,
				offset = 0,
			}

			sdl.BindGPUVertexBuffers(render_pass, 0, &v_binding, 1)

			i_binding := sdl.GPUBufferBinding {
				buffer = index_buffer,
				offset = 0,
			}

			sdl.BindGPUIndexBuffer(render_pass, i_binding, ._16BIT)

			sampler_binding := sdl.GPUTextureSamplerBinding {
				texture = texture,
				sampler = sampler,
			}

			sdl.BindGPUFragmentSamplers(render_pass, 0, &sampler_binding, 1)
			sdl.PushGPUVertexUniformData(cmd_buf, 0, &mvp, u32(size_of(mvp)))

			// Draw cube
			sdl.DrawGPUIndexedPrimitives(render_pass, 36, 1, 0, 0, 0)
			sdl.EndGPURenderPass(render_pass)
		}

		if !sdl.SubmitGPUCommandBuffer(cmd_buf) {
			fmt.eprintfln("Cannot send command buffer: %s", sdl.GetError())
		}
	}
}

