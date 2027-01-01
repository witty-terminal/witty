#if (defined(__linux__) || defined(__FreeBSD__)) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "gl_dispatch.h"
#include <glad/gl.h>
#include <string.h>

#if defined(__linux__) || defined(__FreeBSD__)
#include <dlfcn.h>
#endif

#if defined(_MSC_VER)
#define WITTY_GL_THREAD_LOCAL __declspec(thread)
#else
#define WITTY_GL_THREAD_LOCAL _Thread_local
#endif

static WITTY_GL_THREAD_LOCAL GladGLContext witty_gl_context;
static WITTY_GL_THREAD_LOCAL int witty_gl_loaded_version = 0;
static int witty_gl_info_logged = 0;

#if defined(__linux__) || defined(__FreeBSD__)
typedef void *(*witty_egl_get_current_context_fn)(void);
typedef void (*(*witty_egl_get_proc_address_fn)(const char *procname))(void);
static witty_egl_get_proc_address_fn witty_egl_proc_fn = 0;
static void *witty_gl_fallback_lib0 = 0;
static void *witty_gl_fallback_lib1 = 0;

static GLADapiproc witty_egl_get_proc(const char *name) {
	if (witty_egl_proc_fn != 0) {
		GLADapiproc proc = (GLADapiproc)witty_egl_proc_fn(name);
		if (proc != 0) {
			return proc;
		}
	}
	void *sym = dlsym(RTLD_DEFAULT, name);
	if (sym != 0) {
		return (GLADapiproc)sym;
	}
	if (witty_gl_fallback_lib0 == 0) {
		witty_gl_fallback_lib0 = dlopen("libOpenGL.so.0", RTLD_LAZY | RTLD_NOLOAD);
		if (witty_gl_fallback_lib0 == 0) {
			witty_gl_fallback_lib0 = dlopen("libOpenGL.so.0", RTLD_LAZY | RTLD_LOCAL);
		}
	}
	if (witty_gl_fallback_lib0 != 0) {
		sym = dlsym(witty_gl_fallback_lib0, name);
		if (sym != 0) {
			return (GLADapiproc)sym;
		}
	}
	if (witty_gl_fallback_lib1 == 0) {
		witty_gl_fallback_lib1 = dlopen("libGL.so.1", RTLD_LAZY | RTLD_NOLOAD);
		if (witty_gl_fallback_lib1 == 0) {
			witty_gl_fallback_lib1 = dlopen("libGL.so.1", RTLD_LAZY | RTLD_LOCAL);
		}
	}
	if (witty_gl_fallback_lib1 != 0) {
		sym = dlsym(witty_gl_fallback_lib1, name);
		if (sym != 0) {
			return (GLADapiproc)sym;
		}
	}
	return 0;
}

static int witty_try_load_egl(void) {
	void *egl_lib = dlopen("libEGL.so.1", RTLD_LAZY | RTLD_NOLOAD);
	if (egl_lib == 0) {
		egl_lib = dlopen("libEGL.so.1", RTLD_LAZY | RTLD_LOCAL);
	}
	if (egl_lib == 0) {
		egl_lib = dlopen("libEGL.so", RTLD_LAZY | RTLD_LOCAL);
	}
	if (egl_lib == 0) {
		return 0;
	}
	witty_egl_get_current_context_fn get_ctx =
		(witty_egl_get_current_context_fn)dlsym(egl_lib, "eglGetCurrentContext");
	witty_egl_get_proc_address_fn get_proc =
		(witty_egl_get_proc_address_fn)dlsym(egl_lib, "eglGetProcAddress");
	if (get_ctx == 0 || get_proc == 0 || get_ctx() == 0) {
		return 0;
	}
	witty_egl_proc_fn = get_proc;
	return gladLoadGLContext(&witty_gl_context, witty_egl_get_proc);
}
#endif

int witty_gl_load(void *get_proc_address) {
	int ver = 0;
	if (get_proc_address != 0) {
		ver = gladLoadGLContext(&witty_gl_context, (GLADloadfunc)get_proc_address);
	} else {
#if defined(__linux__) || defined(__FreeBSD__)
		ver = witty_try_load_egl();
		if (ver == 0) {
			ver = gladLoaderLoadGLContext(&witty_gl_context);
		}
#else
		ver = gladLoaderLoadGLContext(&witty_gl_context);
#endif
	}
	witty_gl_loaded_version = ver;
	return ver;
}

void witty_gl_unload(void) {
	gladLoaderUnloadGLContext(&witty_gl_context);
	memset(&witty_gl_context, 0, sizeof(witty_gl_context));
	witty_gl_loaded_version = 0;
}

int witty_glVertexBindingDivisor(unsigned int bindingindex, unsigned int divisor) {
	if (witty_gl_context.VertexBindingDivisor == 0) {
		return 0;
	}
	witty_gl_context.VertexBindingDivisor(bindingindex, divisor);
	return 1;
}

int witty_glVertexAttribBinding(unsigned int attribindex, unsigned int bindingindex) {
	if (witty_gl_context.VertexAttribBinding == 0) {
		return 0;
	}
	witty_gl_context.VertexAttribBinding(attribindex, bindingindex);
	return 1;
}

int witty_glVertexAttribFormat(
	unsigned int attribindex,
	int size,
	unsigned int type,
	unsigned char normalized,
	unsigned int relativeoffset
) {
	if (witty_gl_context.VertexAttribFormat == 0) {
		return 0;
	}
	witty_gl_context.VertexAttribFormat(attribindex, size, type, normalized, relativeoffset);
	return 1;
}

int witty_glVertexAttribIFormat(
	unsigned int attribindex,
	int size,
	unsigned int type,
	unsigned int relativeoffset
) {
	if (witty_gl_context.VertexAttribIFormat == 0) {
		return 0;
	}
	witty_gl_context.VertexAttribIFormat(attribindex, size, type, relativeoffset);
	return 1;
}

int witty_glVertexAttribLFormat(
	unsigned int attribindex,
	int size,
	unsigned int type,
	unsigned int relativeoffset
) {
	if (witty_gl_context.VertexAttribLFormat == 0) {
		return 0;
	}
	witty_gl_context.VertexAttribLFormat(attribindex, size, type, relativeoffset);
	return 1;
}

int witty_glBindVertexBuffer(
	unsigned int bindingindex,
	unsigned int buffer,
	intptr_t offset,
	int stride
) {
	if (witty_gl_context.BindVertexBuffer == 0) {
		return 0;
	}
	witty_gl_context.BindVertexBuffer(bindingindex, buffer, offset, stride);
	return 1;
}

int witty_glBlitFramebuffer(
	int src_x0,
	int src_y0,
	int src_x1,
	int src_y1,
	int dst_x0,
	int dst_y0,
	int dst_x1,
	int dst_y1,
	unsigned int mask,
	unsigned int filter
) {
	if (witty_gl_context.BlitFramebuffer == 0) {
		return 0;
	}
	witty_gl_context.BlitFramebuffer(src_x0, src_y0, src_x1, src_y1, dst_x0, dst_y0, dst_x1, dst_y1, mask, filter);
	return 1;
}

int witty_glDebugMessageCallback(void *callback, void *user_param) {
	if (witty_gl_context.DebugMessageCallback == 0) {
		return 0;
	}
	witty_gl_context.DebugMessageCallback((GLDEBUGPROC)callback, user_param);
	return 1;
}

void *witty_glFenceSync(unsigned int condition, unsigned int flags) {
	if (witty_gl_context.FenceSync == 0) {
		return 0;
	}
	return (void *)witty_gl_context.FenceSync((GLenum)condition, (GLbitfield)flags);
}

unsigned int witty_glClientWaitSync(void *sync, unsigned int flags, uint64_t timeout) {
	if (witty_gl_context.ClientWaitSync == 0 || sync == 0) {
		return GL_WAIT_FAILED;
	}
	return (unsigned int)witty_gl_context.ClientWaitSync((GLsync)sync, (GLbitfield)flags, (GLuint64)timeout);
}

void witty_glDeleteSync(void *sync) {
	if (witty_gl_context.DeleteSync != 0 && sync != 0) {
		witty_gl_context.DeleteSync((GLsync)sync);
	}
}

unsigned char witty_glIsSync(void *sync) {
	if (witty_gl_context.IsSync == 0 || sync == 0) {
		return GL_FALSE;
	}
	return (unsigned char)witty_gl_context.IsSync((GLsync)sync);
}

int witty_gl_version_packed(void) {
	return witty_gl_loaded_version;
}

const char *witty_gl_get_string(unsigned int name) {
	if (witty_gl_loaded_version == 0 || witty_gl_context.GetString == 0) {
		return "";
	}
	const char *s = (const char *)witty_gl_context.GetString((GLenum)name);
	return s != 0 ? s : "";
}

int witty_gl_mark_info_logged(void) {
#if defined(_MSC_VER)
	int prev = witty_gl_info_logged;
	witty_gl_info_logged = 1;
	return prev == 0 ? 1 : 0;
#else
	int prev = __atomic_exchange_n(&witty_gl_info_logged, 1, __ATOMIC_RELAXED);
	return prev == 0 ? 1 : 0;
#endif
}

int witty_gl_has_extension(const char *name) {
	if (name == 0 || witty_gl_loaded_version == 0) {
		return 0;
	}
	if (witty_gl_context.VERSION_3_0 && witty_gl_context.GetIntegerv != 0 && witty_gl_context.GetStringi != 0) {
		GLint count = 0;
		witty_gl_context.GetIntegerv(GL_NUM_EXTENSIONS, &count);
		for (GLint i = 0; i < count; ++i) {
			const char *ext = (const char *)witty_gl_context.GetStringi(GL_EXTENSIONS, (GLuint)i);
			if (ext != 0 && strcmp(ext, name) == 0) {
				return 1;
			}
		}
		return 0;
	}
	if (witty_gl_context.GetString != 0) {
		const char *exts = (const char *)witty_gl_context.GetString(GL_EXTENSIONS);
		if (exts == 0) {
			return 0;
		}
		size_t len = strlen(name);
		const char *cur = exts;
		while ((cur = strstr(cur, name)) != 0) {
			if ((cur == exts || cur[-1] == ' ') && (cur[len] == ' ' || cur[len] == '\0')) {
				return 1;
			}
			cur += len;
		}
	}
	return 0;
}

int witty_gl_has_khr_debug(void) {
	if (witty_gl_loaded_version == 0 || witty_gl_context.DebugMessageCallback == 0) {
		return 0;
	}
	return witty_gl_context.VERSION_4_3 || witty_gl_has_extension("GL_KHR_debug");
}

int witty_gl_has_ssbo(void) {
	if (witty_gl_loaded_version == 0 || witty_gl_context.BindBufferBase == 0) {
		return 0;
	}
	return witty_gl_context.VERSION_4_3 || witty_gl_has_extension("GL_ARB_shader_storage_buffer_object");
}

int witty_gl_has_vertex_attrib_binding(void) {
	if (witty_gl_loaded_version == 0) {
		return 0;
	}
	if (witty_gl_context.VertexAttribBinding == 0 ||
		witty_gl_context.VertexAttribFormat == 0 ||
		witty_gl_context.VertexAttribIFormat == 0 ||
		witty_gl_context.BindVertexBuffer == 0 ||
		witty_gl_context.VertexBindingDivisor == 0) {
		return 0;
	}
	return witty_gl_context.VERSION_4_3 || witty_gl_has_extension("GL_ARB_vertex_attrib_binding");
}

int witty_gl_has_sync(void) {
	if (witty_gl_loaded_version == 0) {
		return 0;
	}
	return witty_gl_context.FenceSync != 0 &&
		witty_gl_context.ClientWaitSync != 0 &&
		witty_gl_context.DeleteSync != 0;
}

int witty_gl_has_texture_buffer(void) {
	if (witty_gl_loaded_version == 0 || witty_gl_context.TexBuffer == 0) {
		return 0;
	}
	return witty_gl_context.VERSION_3_1 || witty_gl_has_extension("GL_ARB_texture_buffer_object");
}

int witty_gl_read_rgba8(int width, int height, void *pixels) {
	if (!witty_gl_context.ReadPixels) {
		return 0;
	}

	const GLenum pack_options[] = {
		GL_PACK_ALIGNMENT, GL_PACK_ROW_LENGTH, GL_PACK_SKIP_ROWS, GL_PACK_SKIP_PIXELS,
	};
	const GLint pack_values[] = {4, 0, 0, 0};
	GLint previous[4];
	GLint pack_buffer;
	witty_gl_context.GetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &pack_buffer);
	witty_gl_context.BindBuffer(GL_PIXEL_PACK_BUFFER, 0);
	for (int i = 0; i < 4; ++i) {
		witty_gl_context.GetIntegerv(pack_options[i], &previous[i]);
		witty_gl_context.PixelStorei(pack_options[i], pack_values[i]);
	}
	witty_gl_context.ReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
	for (int i = 0; i < 4; ++i) {
		witty_gl_context.PixelStorei(pack_options[i], previous[i]);
	}
	witty_gl_context.BindBuffer(GL_PIXEL_PACK_BUFFER, (GLuint)pack_buffer);
	return 1;
}

static const GLubyte *witty_gl_test_get_string(GLenum name) {
	if (name == GL_VERSION) {
		return (const GLubyte *)"4.3 Witty Glad test";
	}
	return (const GLubyte *)"";
}

static const GLubyte *witty_gl_test_get_string_gl33(GLenum name) {
	if (name == GL_VERSION) {
		return (const GLubyte *)"3.3.0 Witty Glad test";
	}
	return (const GLubyte *)"";
}

static const GLubyte *witty_gl_test_get_string_gl21(GLenum name) {
	if (name == GL_VERSION) {
		return (const GLubyte *)"2.1 Witty Glad test";
	}
	return (const GLubyte *)"";
}

static const GLubyte *witty_gl_test_get_stringi_gl33(GLenum name, GLuint index) {
	if (name == GL_EXTENSIONS && index == 0) {
		return (const GLubyte *)"GL_ARB_texture_buffer_object";
	}
	return (const GLubyte *)"";
}

static void witty_gl_test_get_integerv(GLenum name, GLint *value) {
	if (name == GL_VIEWPORT) {
		value[0] = 7;
		value[1] = 11;
		value[2] = 640;
		value[3] = 480;
	} else if (value != 0) {
		*value = 0;
	}
}

static void witty_gl_test_get_integerv_gl33(GLenum name, GLint *value) {
	if (name == GL_NUM_EXTENSIONS && value != 0) {
		*value = 1;
		return;
	}
	witty_gl_test_get_integerv(name, value);
}

static GLenum witty_gl_test_get_error(void) {
	return GL_NO_ERROR;
}

static void witty_gl_test_noop(void) {
}

static GLADapiproc witty_gl_test_resolver(const char *name) {
	if (strcmp(name, "glGetString") == 0) {
		return (GLADapiproc)witty_gl_test_get_string;
	}
	if (strcmp(name, "glGetIntegerv") == 0) {
		return (GLADapiproc)witty_gl_test_get_integerv;
	}
	if (strcmp(name, "glGetError") == 0) {
		return (GLADapiproc)witty_gl_test_get_error;
	}
	return (GLADapiproc)witty_gl_test_noop;
}

static GLADapiproc witty_gl_test_resolver_gl33(const char *name) {
	if (strcmp(name, "glGetString") == 0) {
		return (GLADapiproc)witty_gl_test_get_string_gl33;
	}
	if (strcmp(name, "glGetStringi") == 0) {
		return (GLADapiproc)witty_gl_test_get_stringi_gl33;
	}
	if (strcmp(name, "glGetIntegerv") == 0) {
		return (GLADapiproc)witty_gl_test_get_integerv_gl33;
	}
	if (strcmp(name, "glGetError") == 0) {
		return (GLADapiproc)witty_gl_test_get_error;
	}
	if (strcmp(name, "glDebugMessageCallback") == 0 ||
		strcmp(name, "glBindVertexBuffer") == 0 ||
		strcmp(name, "glVertexAttribBinding") == 0 ||
		strcmp(name, "glVertexAttribFormat") == 0 ||
		strcmp(name, "glVertexAttribIFormat") == 0 ||
		strcmp(name, "glVertexAttribLFormat") == 0 ||
		strcmp(name, "glVertexBindingDivisor") == 0) {
		return 0;
	}
	return (GLADapiproc)witty_gl_test_noop;
}

static GLADapiproc witty_gl_test_resolver_gl21(const char *name) {
	if (strcmp(name, "glGetString") == 0) {
		return (GLADapiproc)witty_gl_test_get_string_gl21;
	}
	if (strcmp(name, "glGetIntegerv") == 0) {
		return (GLADapiproc)witty_gl_test_get_integerv;
	}
	if (strcmp(name, "glGetError") == 0) {
		return (GLADapiproc)witty_gl_test_get_error;
	}
	if (strcmp(name, "glTexBuffer") == 0 ||
		strcmp(name, "glDebugMessageCallback") == 0 ||
		strcmp(name, "glFenceSync") == 0) {
		return 0;
	}
	return (GLADapiproc)witty_gl_test_noop;
}

void *witty_gl_test_resolver_pointer(void) {
	return (void *)witty_gl_test_resolver;
}

void *witty_gl_test_resolver_gl33_pointer(void) {
	return (void *)witty_gl_test_resolver_gl33;
}

void *witty_gl_test_resolver_gl21_pointer(void) {
	return (void *)witty_gl_test_resolver_gl21;
}

int witty_gl_test_context_loaded(void) {
	return witty_gl_context.GetString != 0 &&
		witty_gl_context.GetIntegerv != 0 &&
		witty_gl_context.GetError != 0;
}

#define WITTY_GL_DEFINE(type, keyword, name, params, args) \
    type witty_gl##name params { keyword witty_gl_context.name args; }
WITTY_GL_DISPATCH(WITTY_GL_DEFINE)
#undef WITTY_GL_DEFINE
