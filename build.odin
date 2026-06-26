package build

import libc "core:c/libc"
import "core:fmt"
import "core:os"

GLSL_VERTEX_SHADER: string : `
#version 450

layout(location = 0) in vec3 in_pos;
layout(location = 1) in vec2 in_uv;
layout(location = 0) out vec2 frag_uv;

layout(set = 1, binding = 0) uniform PushConstants {
	mat4 mvp;
} pcs;

void main() {
	gl_Position = pcs.mvp * vec4(in_pos, 1.0);

	frag_uv = in_uv;
}
`

GLSL_FRAGMENT_SHADER: string : `
#version 450

layout(location = 0) in vec2 frag_uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D tex_sampler;

void main() {
	out_color = texture(tex_sampler, frag_uv);
}
`

run :: proc(cmd: string) -> bool {
	cmd_cstr := cstring(raw_data(fmt.tprintf("%s\x00", cmd)))

	return libc.system(cmd_cstr) == 0
}

cleanup_temp_files :: proc() {
	_ = os.remove("temp_shader.vert")
	_ = os.remove("temp_shader.frag")
}

main :: proc() {
	fmt.println("--- Start build ---")

	if !os.exists("shaders") {
		fmt.println("Dir `shaders` not found. Creating..")

		if err := os.make_directory("shaders"); err != nil {
			fmt.eprintfln("Error: Cannot create `shaders` dir: %v", err)

			os.exit(1)
		}
	}

	fmt.println("-> Compile temp shaders..")

	if err := os.write_entire_file("temp_shader.vert", transmute([]u8)GLSL_VERTEX_SHADER);
	   err != nil {
		fmt.eprintfln("Error: Cannot write temp file `temp_shader.vert`: %v", err)

		os.exit(1)
	}

	if err := os.write_entire_file("temp_shader.frag", transmute([]u8)GLSL_FRAGMENT_SHADER);
	   err != nil {
		fmt.eprintfln("Error: Cannot write temp file `temp_shader.frag`: %v", err)

		os.exit(1)
	}

	fmt.println("-> Compile shaders to SPIR-V..")

	if !run("glslang -V temp_shader.vert -o shaders/vertex.spv") {
		fmt.eprintln("Error: Cannot compile vertex shader")

		cleanup_temp_files()

		os.exit(1)
	}

	if !run("glslang -V temp_shader.frag -o shaders/fragment.spv") {
		fmt.eprintln("Error: Cannot compile fragment shader")

		cleanup_temp_files()

		os.exit(1)
	}

	cleanup_temp_files()

	fmt.println("-> Build hermes..")

	if !run("odin build src -out:hermes -o:speed") {
		fmt.eprintln("Error: Something went wrong")

		os.exit(1)
	}

	fmt.println("--- Build done ---")
}

