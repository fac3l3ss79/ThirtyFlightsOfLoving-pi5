#!/usr/bin/env bash
# Native Thirty Flights of Loving build for Raspberry Pi OS Bookworm (ARM64).
# Self-contained: includes all ARM64 and SDL2 audio fixes.
# Engine and game module source: upstream GNU GPL v2 (see README.md).
set -Eeuo pipefail

REV=245e73bb183396319d75d4ca79e4421670a73be3
UPSTREAM=https://github.com/blendogames/thirtyflightsofloving.git
SRC="${TFOL_SOURCE_DIR:-$HOME/src/thirtyflightsofloving-rpi5}"
DEST="${TFOL_INSTALL_DIR:-$HOME/Jogos/ThirtyFlightsOfLoving-arm64}"
JOBS="${JOBS:-$(nproc)}"
COMPILER="${CC:-gcc-12}"
ARM_FLAGS="${ARM64_CFLAGS:--mcpu=cortex-a76}"
ASSETS=""

usage() {
    cat <<'HELP'
Usage: bash build-tfol-rpi5.sh [ORIGINAL_GAME_DIRECTORY]

Install dependencies first:
  sudo apt update
  sudo apt install -y build-essential gcc-12 git rsync file \
    libsdl2-dev libgl-dev libglu1-mesa-dev libpng-dev libjpeg62-turbo-dev \
    libvorbis-dev libogg-dev zlib1g-dev mesa-utils

The ARM64 and SDL2 audio patches are embedded in this script.
Optionally pass an existing, licensed game's directory containing baseq2/.
The script copies data into a separate native installation (no original
executables or libraries are copied). Without that argument, copy baseq2/
yourself after building, but retain the new ARM64 game module.

Overrides:
  TFOL_SOURCE_DIR   (default ~/src/thirtyflightsofloving-rpi5)
  TFOL_INSTALL_DIR  (default ~/Jogos/ThirtyFlightsOfLoving-arm64)
  JOBS              (default nproc)
  CC                (default gcc-12)
  ARM64_CFLAGS      (default -mcpu=cortex-a76)
HELP
}
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then usage; exit 0; fi
if (( $# > 1 )); then usage >&2; exit 2; fi
if (( $# == 1 )); then ASSETS="$(realpath -e -- "$1")"; fi
[[ "$(uname -m)" == aarch64 ]] || { echo "Run on a 64-bit ARM Linux OS (aarch64)." >&2; exit 1; }
[[ "$(dpkg --print-architecture)" == arm64 ]] || { echo "An ARM64 userspace is required." >&2; exit 1; }
if ! grep -q '^VERSION_CODENAME=bookworm$' /etc/os-release; then
    echo "Warning: this script targets Bookworm; other distributions are untested." >&2
fi
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "JOBS must be a positive integer." >&2; exit 2; }
for cmd in git "$COMPILER" make sdl2-config file rsync; do
    command -v "$cmd" >/dev/null || { echo "Missing $cmd; see --help." >&2; exit 1; }
done
if [[ -n "$ASSETS" && ! -d "$ASSETS/baseq2" ]]; then
    echo "Original game directory must contain baseq2/: $ASSETS" >&2; exit 1
fi
DEST="$(realpath -m -- "$DEST")"
SRC="$(realpath -m -- "$SRC")"
[[ "$DEST" != "$SRC" && "$DEST" != "$SRC/"* ]] || { echo "Choose an installation folder outside the source checkout." >&2; exit 1; }
[[ -z "$ASSETS" || "$DEST" != "$ASSETS" && "$DEST" != "$ASSETS/"* ]] || { echo "Choose an installation folder outside the original game directory." >&2; exit 1; }

if [[ ! -e "$SRC" ]]; then
    mkdir -p -- "$(dirname -- "$SRC")"
    git clone --no-checkout --depth 1 "$UPSTREAM" "$SRC"
    if ! git -C "$SRC" cat-file -e "$REV^{commit}" 2>/dev/null; then
        git -C "$SRC" fetch --depth 1 origin "$REV"
    fi
    git -C "$SRC" checkout --detach "$REV"
elif [[ ! -d "$SRC/.git" ]]; then
    echo "Source path exists but is not a Git checkout: $SRC" >&2; exit 1
fi
cd -- "$SRC"
[[ "$(git rev-parse HEAD)" == "$REV" ]] || {
    echo "Source checkout is not the tested revision $REV. Use a fresh TFOL_SOURCE_DIR." >&2; exit 1
}
# Materialise the embedded patches only for the duration of this build.
PATCH_DIR="$(mktemp -d)"
trap 'rm -rf -- "$PATCH_DIR"' EXIT

cat > "$PATCH_DIR/arm64.patch" <<'TFOL_ARM64_PATCH'
diff --git a/Makefile b/Makefile
index c2dcbeb..5ee7228 100644
--- a/Makefile
+++ b/Makefile
@@ -14,7 +14,7 @@
 OSTYPE := $(shell uname -s)
 
 # this nice line comes from the linux kernel makefile
-ARCH := $(shell uname -m | sed -e s/i.86/i386/ -e s/sun4u/sparc/ -e s/sparc64/sparc/ -e s/arm.*/arm/ -e s/sa110/arm/ -e s/alpha/axp/)
+ARCH ?= $(shell uname -m | sed -e s/i.86/i386/ -e s/sun4u/sparc/ -e s/sparc64/sparc/ -e s/arm.*/arm/ -e s/sa110/arm/ -e s/alpha/axp/)
 
 
 ######################################
@@ -58,6 +58,13 @@ BASE_CFLAGS?=
 DEBUG_CFLAGS=$(BASE_CFLAGS) -g -ggdb -Wall -pipe
 RELEASE_CFLAGS=$(BASE_CFLAGS) -O2 -ffast-math -funroll-loops -fomit-frame-pointer -fexpensive-optimizations
 
+ifeq ($(ARCH),aarch64)
+  # Match x86 char semantics and accommodate legacy common symbols/aliasing.
+  BASE_CFLAGS+=-fsigned-char -fcommon -fno-strict-aliasing
+  # The Cortex-A76 is used by Raspberry Pi 5; keep generic ARM64 by default.
+  BASE_CFLAGS+=$(ARM64_CFLAGS)
+endif
+
 ifeq ($(ARCH),i386)
   RELEASE_CFLAGS+=-falign-loops=2 -falign-jumps=2 -falign-functions=2 -fno-strict-aliasing
 endif
@@ -316,8 +323,10 @@ else
 	QUAKE2_OBJS += $(BUILDDIR)/client/cd_unix.o
 endif
 
+ifeq ($(ARCH),i386)
 QUAKE2_AS_OBJS = \
 	$(BUILDDIR)/client/snd_mixa.o
+endif
 
 $(BINDIR)/kmquake2 : $(QUAKE2_OBJS) $(QUAKE2_AS_OBJS) $(QUAKE2_LNX_OBJS)
 	@echo
diff --git a/client/cl_effects.c b/client/cl_effects.c
index 0ebd2f2..49d093d 100644
--- a/client/cl_effects.c
+++ b/client/cl_effects.c
@@ -3174,7 +3174,7 @@ void CL_FlyParticles (vec3_t origin, int count)
 	if (!avelocities[0][0])
 	{
 		for (i=0 ; i<NUMVERTEXNORMALS*3 ; i++)
-			avelocities[0][i] = (rand()&255) * 0.01;
+			avelocities[i / 3][i % 3] = (rand()&255) * 0.01;
 	}
 
 
@@ -3285,7 +3285,7 @@ void CL_BfgParticles (entity_t *ent)
 	if (!avelocities[0][0])
 	{
 		for (i=0 ; i<NUMVERTEXNORMALS*3 ; i++)
-			avelocities[0][i] = (rand()&255) * 0.01;
+			avelocities[i / 3][i % 3] = (rand()&255) * 0.01;
 	}
 
 
diff --git a/client/cl_main.c b/client/cl_main.c
index 699d98b..91cd830 100644
--- a/client/cl_main.c
+++ b/client/cl_main.c
@@ -1377,7 +1377,7 @@ void CL_PingServers_f (void)
 		if (!adr.port)
 			adr.port = BigShort(PORT_SERVER);
         
-        memcpy(&global_adr_server_netadr[i], &adr, sizeof(global_adr_server_netadr));
+        memcpy(&global_adr_server_netadr[i], &adr, sizeof(adr));
 
 		// Send both protocol versions, we'll get a reply from one or the other
 		Netchan_OutOfBandPrint (NS_CLIENT, adr, va("info %i", OLD_PROTOCOL_VERSION));
diff --git a/client/snd_stream.c b/client/snd_stream.c
index 433fa55..35ebba4 100644
--- a/client/snd_stream.c
+++ b/client/snd_stream.c
@@ -112,7 +112,7 @@ static int ovc_close (void *datasource)
 }
 
 
-static int /*long*/ ovc_tell (void *datasource)
+static long ovc_tell (void *datasource)
 {
 	bgTrack_t	*track = (bgTrack_t *)datasource;
 
diff --git a/qcommon/qcommon.h b/qcommon/qcommon.h
index c73436b..8ccd7b0 100644
--- a/qcommon/qcommon.h
+++ b/qcommon/qcommon.h
@@ -31,7 +31,9 @@ Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 
 #define	BASEDIRNAME	"baseq2"
 
-#if defined (_M_X64) || defined (_M_AMD64) || defined (__x86_64__)
+#if defined(__aarch64__)
+#define SAVEDIRNAME "save_aarch64"
+#elif defined (_M_X64) || defined (_M_AMD64) || defined (__x86_64__)
 #define SAVEDIRNAME "save_x64"
 #else
 #define SAVEDIRNAME "save"
@@ -69,6 +71,10 @@ Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 #define	CPUSTRING	"AMD64"
 #define STOCK_Q2_GAME_LIBRARY_NAME "gamei386.so"
 #define KMQ2_GAME_LIBRARY_NAME "kmq2gamex64.so"
+#elif defined __aarch64__
+#define CPUSTRING "AArch64"
+#define STOCK_Q2_GAME_LIBRARY_NAME "gameaarch64.so"
+#define KMQ2_GAME_LIBRARY_NAME "kmq2gameaarch64.so"
 #elif defined __i386__
 #define CPUSTRING "i386"
 #define STOCK_Q2_GAME_LIBRARY_NAME "gamei386.so"
diff --git a/renderer/r_image.c b/renderer/r_image.c
index 52b9c22..d634e8d 100644
--- a/renderer/r_image.c
+++ b/renderer/r_image.c
@@ -1323,7 +1323,7 @@ void jpg_null (j_decompress_ptr cinfo)
 {
 }
 
-unsigned char jpg_fill_input_buffer (j_decompress_ptr cinfo)
+boolean jpg_fill_input_buffer (j_decompress_ptr cinfo)
 {
     VID_Printf(PRINT_ALL, "Premature end of JPEG data\n");
     return 1;
diff --git a/renderer/r_model.c b/renderer/r_model.c
index 2ced916..da5cf6c 100644
--- a/renderer/r_model.c
+++ b/renderer/r_model.c
@@ -703,7 +703,7 @@ void Mod_LoadTexinfo (lump_t *l)
 	for ( i=0 ; i<count ; i++, in++, out++)
 	{
 		for (j=0 ; j<8 ; j++)
-			out->vecs[0][j] = LittleFloat (in->vecs[0][j]);
+			out->vecs[j / 4][j % 4] = LittleFloat (in->vecs[j / 4][j % 4]);
 
 		out->flags = LittleLong (in->flags);
 		next = LittleLong (in->nexttexinfo);
diff --git a/tfol/Makefile b/tfol/Makefile
index 2252b9d..21ed751 100644
--- a/tfol/Makefile
+++ b/tfol/Makefile
@@ -9,6 +9,20 @@ else
 	LDFLAGS := -Wl,--no-undefined
 endif
 
+ARCH ?= $(shell uname -m)
+ifeq ($(ARCH),aarch64)
+	LIBARCHNAME = aarch64
+	ARCH_CFLAGS = -DC_ONLY -fsigned-char -fcommon -fno-strict-aliasing $(ARM64_CFLAGS)
+else
+	LIBARCHNAME = x64
+endif
+
+SDL_CONFIG ?= sdl2-config
+SDL_CFLAGS = $(shell $(SDL_CONFIG) --cflags)
+SDL_LIBS = $(shell $(SDL_CONFIG) --libs)
+
+GAME_LIBRARY = baseq2/kmq2game$(LIBARCHNAME).$(SUFFIX)
+
 TFOL_SRC = \
 	g_abel_camshoot.c \
 	g_abel_civspawner.c \
@@ -100,8 +114,8 @@ TFOL_SRC = \
 
 all:
 	mkdir -p baseq2
-	$(CC) -o baseq2/kmq2gamex64.$(SUFFIX) -O2 -w $(CFLAGS) $(LDFLAGS) -fpic -fPIC -shared $(TFOL_SRC) -lSDL2 -lm
+	$(CC) -o $(GAME_LIBRARY) -O2 -w $(CFLAGS) $(ARCH_CFLAGS) $(SDL_CFLAGS) $(LDFLAGS) -fPIC -shared $(TFOL_SRC) $(SDL_LIBS) -lm
 	cp ../quake2/kmquake2 .
 
 clean:
-	rm -f baseq2/kmq2gamex86_64.$(SUFFIX)
+	rm -f $(GAME_LIBRARY)
diff --git a/unix/qgl_unix.c b/unix/qgl_unix.c
index 7d452d0..1a1a80a 100644
--- a/unix/qgl_unix.c
+++ b/unix/qgl_unix.c
@@ -2675,8 +2675,9 @@ void QGL_Shutdown (void)
 	{
 		SDL_SetRelativeMouseMode(SDL_FALSE);
 		SDL_GL_DeleteContext(glw_state.glContext);
-		SDL_DestroyWindow(glw_state.glWindow);
 	}
+	if (glw_state.glWindow)
+		SDL_DestroyWindow(glw_state.glWindow);
 
 	glw_state.glContext = NULL;
 	glw_state.glWindow = NULL;
@@ -3066,8 +3067,17 @@ qboolean QGL_Init (const char *dllname)
 		putenv( envbuffer );
 	}
 
-//	SDL_Init (SDL_INIT_VIDEO);
-	SDL_Init (SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER);
+	if (SDL_Init (SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER) < 0)
+	{
+		Com_Printf("SDL video initialization failed: %s\n", SDL_GetError());
+		return false;
+	}
+#if defined(__linux__) && defined(__aarch64__)
+	// KMQuake2 uses the desktop OpenGL fixed-function pipeline, not GLES/core.
+	SDL_GL_SetAttribute (SDL_GL_CONTEXT_MAJOR_VERSION, 2);
+	SDL_GL_SetAttribute (SDL_GL_CONTEXT_MINOR_VERSION, 1);
+	SDL_GL_SetAttribute (SDL_GL_CONTEXT_PROFILE_MASK, 0);
+#endif
 	SDL_GL_SetAttribute (SDL_GL_RED_SIZE, 8);
 	SDL_GL_SetAttribute (SDL_GL_GREEN_SIZE, 8);
 	SDL_GL_SetAttribute (SDL_GL_BLUE_SIZE, 8);
@@ -3083,12 +3093,27 @@ qboolean QGL_Init (const char *dllname)
 		720,
 		SDL_WINDOW_OPENGL | SDL_WINDOW_HIDDEN
 	);
+	if (!glw_state.glWindow)
+	{
+		Com_Printf("SDL window creation failed: %s\n", SDL_GetError());
+		return false;
+	}
 #ifdef __linux__
 	SDL_Surface *icon = SDL_LoadBMP(WINDOWNAME ".bmp");
-	SDL_SetWindowIcon(glw_state.glWindow, icon);
-	SDL_FreeSurface(icon);
+	if (icon)
+	{
+		SDL_SetWindowIcon(glw_state.glWindow, icon);
+		SDL_FreeSurface(icon);
+	}
 #endif
 	glw_state.glContext = SDL_GL_CreateContext(glw_state.glWindow);
+	if (!glw_state.glContext)
+	{
+		Com_Printf("SDL OpenGL context creation failed: %s\n", SDL_GetError());
+		SDL_DestroyWindow(glw_state.glWindow);
+		glw_state.glWindow = NULL;
+		return false;
+	}
 	SDL_SetRelativeMouseMode (SDL_TRUE);
 
 	glConfig.allowCDS = true;
diff --git a/unix/sys_unix.c b/unix/sys_unix.c
index 75e5e1f..b294bde 100644
--- a/unix/sys_unix.c
+++ b/unix/sys_unix.c
@@ -38,6 +38,7 @@ Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 #include <sys/wait.h>
 #include <sys/mman.h>
 #include <errno.h>
+#include <time.h>
 
 #include <SDL.h>
 
@@ -257,6 +258,8 @@ void *Sys_GetGameAPI (void *parms)
 	const char *gamename = "kmq2gameaxp." LIB_SUFFIX;
 #elif defined __x86_64__
 	const char *gamename = "kmq2gamex64." LIB_SUFFIX;
+#elif defined __aarch64__
+	const char *gamename = KMQ2_GAME_LIBRARY_NAME;
 #elif defined __powerpc__
 	const char *gamename = "kmq2gameppc." LIB_SUFFIX;
 #elif defined __sparc__
TFOL_ARM64_PATCH

cat > "$PATCH_DIR/audio.patch" <<'TFOL_AUDIO_PATCH'
diff --git a/client/snd_dma.c b/client/snd_dma.c
index 85f5e9e..a6b427f 100644
--- a/client/snd_dma.c
+++ b/client/snd_dma.c
@@ -58,6 +58,8 @@ qboolean	s_registering;
 
 int			soundtime;		// sample PAIRS
 int   		paintedtime; 	// sample PAIRS
+static int sound_buffer_wraps;
+static int sound_oldsamplepos;
 
 // during registration it is possible to have more sounds
 // than could actually be referenced during gameplay,
@@ -171,6 +173,8 @@ void S_Init (void)
 
 		soundtime = 0;
 		paintedtime = 0;
+		sound_buffer_wraps = 0;
+		sound_oldsamplepos = 0;
 
 		Com_Printf ("sound sampling rate: %i\n", dma.speed);
 
@@ -1200,8 +1204,6 @@ void S_Update (vec3_t origin, vec3_t forward, vec3_t right, vec3_t up)
 void GetSoundtime(void)
 {
 	int		samplepos;
-	static	int		buffers;
-	static	int		oldsamplepos;
 	int		fullsamples;
 	
 	fullsamples = dma.samples / dma.channels;
@@ -1210,20 +1212,20 @@ void GetSoundtime(void)
 // calls to S_Update.  Oh well.
 	samplepos = SNDDMA_GetDMAPos();
 
-	if (samplepos < oldsamplepos)
+	if (samplepos < sound_oldsamplepos)
 	{
-		buffers++;					// buffer wrapped
+		sound_buffer_wraps++;					// buffer wrapped
 		
 		if (paintedtime > 0x40000000)
 		{	// time to chop things off to avoid 32 bit limits
-			buffers = 0;
+			sound_buffer_wraps = 0;
 			paintedtime = fullsamples;
 			S_StopAllSounds ();
 		}
 	}
-	oldsamplepos = samplepos;
+	sound_oldsamplepos = samplepos;
 
-	soundtime = buffers*fullsamples + samplepos/dma.channels;
+	soundtime = sound_buffer_wraps*fullsamples + samplepos/dma.channels;
 }
 
 
@@ -1238,7 +1240,10 @@ void S_Update_(void)
 	SNDDMA_BeginPainting ();
 
 	if (!dma.buffer)
+	{
+		SNDDMA_Submit ();
 		return;
+	}
 
 // Updates DMA time
 	GetSoundtime();
diff --git a/unix/snd_sdl.c b/unix/snd_sdl.c
index c5f2b7d..24f312c 100644
--- a/unix/snd_sdl.c
+++ b/unix/snd_sdl.c
@@ -30,157 +30,147 @@
 #include "../client/client.h"
 #include "../client/snd_loc.h"
 
-static int  snd_inited;
-static dma_t *shm;
-
-static void
-paint_audio (void *unused, Uint8 * stream, int len)
+/*
+ * The game thread owns the Quake II mixer and its linked lists.
+ * SDL's audio thread only consumes the DMA ring buffer.  This avoids
+ * mixing concurrently with S_Init, S_StopAllSounds and S_Update.
+ */
+static SDL_AudioDeviceID audio_device;
+static qboolean audio_subsystem_owned;
+static int paint_lock_depth;
+
+static void paint_audio(void *unused, Uint8 *stream, int len)
 {
-	if (shm) {
-		shm->buffer = stream;
-		shm->samplepos += len / (shm->samplebits / 4);
-		// Check for samplepos overflow?
-		S_PaintChannels (shm->samplepos);
+	int bytes_per_sample = dma.samplebits / 8;
+	int buffer_bytes = dma.samples * bytes_per_sample;
+	int pos = dma.samplepos * bytes_per_sample;
+	int count;
+	Uint8 silence = dma.samplebits == 8 ? 0x80 : 0;
+
+	(void)unused;
+	if (!dma.buffer || buffer_bytes <= 0 || bytes_per_sample <= 0) {
+		memset(stream, silence, len);
+		return;
 	}
+
+	while (len > 0) {
+		count = buffer_bytes - pos;
+		if (count > len)
+			count = len;
+		memcpy(stream, dma.buffer + pos, count);
+		/* Do not replay old samples if the game temporarily stops mixing. */
+		memset(dma.buffer + pos, silence, count);
+		stream += count;
+		len -= count;
+		pos += count;
+		if (pos == buffer_bytes)
+			pos = 0;
+	}
+
+	dma.samplepos = pos / bytes_per_sample;
 }
 
-qboolean
-SNDDMA_Init (void)
+qboolean SNDDMA_Init(void)
 {
-	SDL_AudioSpec desired, obtained;
-	int desired_bits, freq;
-	
-	if (SDL_WasInit(SDL_INIT_EVERYTHING) == 0) {
-		if (SDL_Init(SDL_INIT_AUDIO) < 0) {
-			Com_Printf ("Couldn't init SDL audio: %s\n", SDL_GetError ());
-			return 0;
-		}
-	} else if (SDL_WasInit(SDL_INIT_AUDIO) == 0) {
+	SDL_AudioSpec desired = {0}, obtained = {0};
+	int desired_bits, freq, channels, frames;
+
+	if (audio_device)
+		return true;
+
+	if (!SDL_WasInit(SDL_INIT_AUDIO)) {
 		if (SDL_InitSubSystem(SDL_INIT_AUDIO) < 0) {
-			Com_Printf ("Couldn't init SDL audio: %s\n", SDL_GetError ());
-			return 0;
+			Com_Printf("Couldn't init SDL audio: %s\n", SDL_GetError());
+			return false;
 		}
+		audio_subsystem_owned = true;
 	}
-	
-	snd_inited = 0;
-	desired_bits = (Cvar_Get("sndbits", "16", CVAR_ARCHIVE))->value;
-
-	/* Set up the desired format */
-	freq = (Cvar_Get("s_khz", "0", CVAR_ARCHIVE))->value;
-	if (freq == 44)
-		desired.freq = 44100;
-	else if (freq == 22)
-		desired.freq = 22050;
-	else
-		desired.freq = 11025;
-	
-	switch (desired_bits) {
-		case 8:
-			desired.format = AUDIO_U8;
-			break;
-		case 16:
-			if (SDL_BYTEORDER == SDL_BIG_ENDIAN)
-				desired.format = AUDIO_S16MSB;
-			else
-				desired.format = AUDIO_S16LSB;
-			break;
-		default:
-			Com_Printf ("Unknown number of audio bits: %d\n", desired_bits);
-			return 0;
+
+	desired_bits = (int)Cvar_Get("sndbits", "16", CVAR_ARCHIVE)->value;
+	freq = (int)Cvar_Get("s_khz", "22", CVAR_ARCHIVE)->value;
+	channels = (int)Cvar_Get("sndchannels", "2", CVAR_ARCHIVE)->value;
+	if (channels != 1 && channels != 2)
+		channels = 2;
+
+	switch (freq) {
+	case 48: desired.freq = 48000; break;
+	case 44: desired.freq = 44100; break;
+	case 22: desired.freq = 22050; break;
+	default: desired.freq = 11025; break;
 	}
-	desired.channels = (Cvar_Get("sndchannels", "2", CVAR_ARCHIVE))->value;
-	
-	if (desired.freq == 44100)
-		desired.samples = 2048;
-	else if (desired.freq == 22050)
-		desired.samples = 1024;
-	else
-		desired.samples = 512;
-	
+	desired.format = desired_bits == 8 ? AUDIO_U8 : AUDIO_S16SYS;
+	desired.channels = channels;
+	desired.samples = desired.freq >= 44100 ? 2048 :
+	                  desired.freq >= 22050 ? 1024 : 512;
 	desired.callback = paint_audio;
-	
-	/* Open the audio device */
-	if (SDL_OpenAudio (&desired, &obtained) < 0) {
-		Com_Printf ("Couldn't open SDL audio: %s\n", SDL_GetError ());
-		return 0;
+
+	/* No format/frequency/channel changes: SDL converts if necessary. */
+	audio_device = SDL_OpenAudioDevice(NULL, 0, &desired, &obtained, 0);
+	if (!audio_device) {
+		Com_Printf("Couldn't open SDL audio: %s\n", SDL_GetError());
+		goto fail;
 	}
 
-	/* Make sure we can support the audio format */
-	switch (obtained.format) {
-		case AUDIO_U8:
-			/* Supported */
-			break;
-		case AUDIO_S16LSB:
-		case AUDIO_S16MSB:
-			if (((obtained.format == AUDIO_S16LSB) &&
-				 (SDL_BYTEORDER == SDL_LIL_ENDIAN)) ||
-				((obtained.format == AUDIO_S16MSB) &&
-				 (SDL_BYTEORDER == SDL_BIG_ENDIAN))) {
-				/* Supported */
-				break;
-			}
-			/* Unsupported, fall through */ ;
-		default:
-			/* Not supported -- force SDL to do our bidding */
-			SDL_CloseAudio ();
-			if (SDL_OpenAudio (&desired, NULL) < 0) {
-				Com_Printf ("Couldn't open SDL audio: %s\n", SDL_GetError ());
-				return 0;
-			}
-			memcpy (&obtained, &desired, sizeof (desired));
-			break;
+	/* A power-of-two DMA ring, several callback periods long. */
+	frames = 1;
+	while (frames < obtained.samples * 8)
+		frames *= 2;
+
+	dma.samplebits = SDL_AUDIO_BITSIZE(obtained.format);
+	dma.speed = obtained.freq;
+	dma.channels = obtained.channels;
+	dma.samples = frames * dma.channels;
+	dma.samplepos = 0;
+	dma.submission_chunk = 1;
+	dma.buffer = malloc(dma.samples * (dma.samplebits / 8));
+	if (!dma.buffer) {
+		Com_Printf("Couldn't allocate SDL audio buffer.\n");
+		goto fail;
 	}
-	SDL_PauseAudio (0);
-
-	/* Fill the audio DMA information block */
-	shm = &dma;
-	shm->samplebits = (obtained.format & 0xFF);
-	shm->speed = obtained.freq;
-	shm->channels = obtained.channels;
-	shm->samples = obtained.samples * shm->channels;
-	shm->samplepos = 0;
-	shm->submission_chunk = 1;
-	shm->buffer = NULL;
-
-	snd_inited = 1;
-	return 1;
+	memset(dma.buffer, obtained.silence, dma.samples * (dma.samplebits / 8));
+	paint_lock_depth = 0;
+	Com_Printf("SDL audio: %s, %d Hz, %d channels, %d bits\n",
+	           SDL_GetCurrentAudioDriver(), dma.speed, dma.channels, dma.samplebits);
+	/* Publish the fully initialised ring before starting the audio thread. */
+	SDL_PauseAudioDevice(audio_device, 0);
+	return true;
+
+fail:
+	SNDDMA_Shutdown();
+	return false;
 }
 
-int
-SNDDMA_GetDMAPos (void)
+int SNDDMA_GetDMAPos(void)
 {
-	return shm->samplepos;
+	return dma.samplepos;
 }
 
-void
-SNDDMA_Shutdown (void)
+void SNDDMA_Shutdown(void)
 {
-	if (snd_inited) {
-		SDL_CloseAudio ();
-		snd_inited = 0;
+	if (audio_device) {
+		/* SDL_CloseAudioDevice waits for the callback to finish. */
+		SDL_CloseAudioDevice(audio_device);
+		audio_device = 0;
 	}
-
-	if (SDL_WasInit(SDL_INIT_EVERYTHING) == SDL_INIT_AUDIO)
-		SDL_Quit();
-	else
+	free(dma.buffer);
+	memset(&dma, 0, sizeof(dma));
+	paint_lock_depth = 0;
+	if (audio_subsystem_owned) {
 		SDL_QuitSubSystem(SDL_INIT_AUDIO);
+		audio_subsystem_owned = false;
+	}
 }
 
-/*
-
-	SNDDMA_Submit
-
-	Send sound to device if buffer isn't really the dma buffer
-
-*/
-void
-SNDDMA_Submit (void)
+void SNDDMA_Submit(void)
 {
+	if (audio_device && paint_lock_depth > 0 && --paint_lock_depth == 0)
+		SDL_UnlockAudioDevice(audio_device);
 }
 
-
 void SNDDMA_BeginPainting(void)
-{    
+{
+	if (audio_device && paint_lock_depth++ == 0)
+		SDL_LockAudioDevice(audio_device);
 }
 
 /*
TFOL_AUDIO_PATCH

apply_patch_once() {
    local patch="$1" description="$2"
    if git apply --check "$patch" 2>/dev/null; then
        git apply "$patch"
        echo "$description patch applied."
    elif git apply --reverse --check "$patch" 2>/dev/null; then
        echo "$description patch already applied."
    else
        echo "$description patch does not apply cleanly. Use a fresh TFOL_SOURCE_DIR." >&2
        git apply --check "$patch" || true
        exit 1
    fi
}

apply_patch_once "$PATCH_DIR/arm64.patch" "ARM64"
apply_patch_once "$PATCH_DIR/audio.patch" "SDL2 audio"

echo "Building engine ($COMPILER, $ARM_FLAGS)..."
make clean
make -j"$JOBS" release ARCH=aarch64 CC="$COMPILER" ARM64_CFLAGS="$ARM_FLAGS" 2>&1 | tee "$SRC/build-engine-rpi5.log"
echo "Building TFOL ARM64 game module..."
make -C tfol clean ARCH=aarch64
make -C tfol ARCH=aarch64 CC="$COMPILER" ARM64_CFLAGS="$ARM_FLAGS" 2>&1 | tee "$SRC/build-game-rpi5.log"

engine="$SRC/quake2/kmquake2"
module="$SRC/tfol/baseq2/kmq2gameaarch64.so"
for artifact in "$engine" "$module"; do
    file "$artifact"
    file -b "$artifact" | grep -q 'ARM aarch64' || { echo "Unexpected architecture: $artifact" >&2; exit 1; }
done

mkdir -p -- "$DEST/baseq2"
if [[ -n "$ASSETS" ]]; then
    rsync -a --ignore-existing --exclude='*.so' --exclude='*.so.*' --exclude='*.dll' \
        --exclude='*.dylib' --exclude='*.exe' --exclude='/save/' --exclude='/save_x64/' \
        --exclude='/save_aarch64/' -- "$ASSETS/baseq2/" "$DEST/baseq2/"
    if [[ -f "$ASSETS/Thirty Flights of Loving.bmp" && ! -e "$DEST/Thirty Flights of Loving.bmp" ]]; then
        cp -- "$ASSETS/Thirty Flights of Loving.bmp" "$DEST/"
    fi
fi
install -m 755 -- "$engine" "$DEST/tfol"
install -m 755 -- "$module" "$DEST/baseq2/kmq2gameaarch64.so"

cat > "$DEST/run.sh" <<'LAUNCHER'
#!/usr/bin/env bash
set -e
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
exec ./tfol "$@"
LAUNCHER
chmod +x -- "$DEST/run.sh"

echo "Build complete: $DEST"
if [[ -z "$ASSETS" ]]; then
    echo "Copy your original licensed game's baseq2/ data into $DEST/baseq2/."
    echo "Keep the new kmq2gameaarch64.so, and do not copy bundled x86 libraries."
fi
printf 'Launch: cd %q && ./run.sh\n' "$DEST"
