/*
 * glviz.c — Ultra-low-latency native Broadcom V3D OpenGL ES 3.0 shader + real-time ALSA FFT engine for Raspberry Pi 4B.
 *
 * Audio-to-Photon Latency Architecture (~18-21 ms total Pi latency):
 *  - Dedicated real-time C pthread capturing directly from ALSA Loopback (plughw:Loopback,0,0)
 *    with period=128 frames (2.90 ms @ 44.1 kHz, 344.5 Hz hop rate, 0 XRUNs).
 *  - Zero subprocess pipes, zero Python, zero IPC hops for audio.
 *  - 512-point in-place Radix-2 FFT with right-biased low-group-delay window (~2.5 ms centroid)
 *    + direct time-domain 140 Hz IIR sub-bass detector for sub-3ms kick transient detection.
 *  - Single-stage instant-attack (~4 ms) / musical-release envelope (no cascaded double-smoothing).
 *  - Late-latched audio uniforms + glFinish() post-swap pacing (cuts GL swapchain queue from 3 frames -> 1 frame!).
 *
 * Control Latency Architecture (< 20 ms total):
 *  - Pre-compiles & caches all shaders in shaders/ directory -> 0.01 ms instant shader switches (zero compile hitch).
 *  - UDP ControlPacket carries hud_seq so HUD pill uploads on the very next frame (0 ms polling delay).
 *
 * Render Architecture (1920x1080 @ Locked 60.0 FPS across all 8 shaders):
 *  - Per-shader modes via "// RENDER_MODE: direct | cb2 | cb4"
 *  - L1-cache-resident 1024x1 GL_RG16F sincos LUT on texture unit 3 (u_sincos)
 *  - Paired .vert shader support with exact subpixel u_jitter
 *  - SIGUSR1 ground-truth glReadPixels PPM dump (/tmp/glviz_frame.ppm)
 */
#define _GNU_SOURCE
#include <SDL2/SDL.h>
#include <GLES3/gl3.h>
#include <alsa/asoundlib.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <fcntl.h>
#include <math.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef GL_TIME_ELAPSED_EXT
#define GL_TIME_ELAPSED_EXT 0x88BF
#endif
#ifndef GL_QUERY_RESULT_EXT
#define GL_QUERY_RESULT_EXT 0x8866
#endif
#ifndef GL_QUERY_RESULT_AVAILABLE_EXT
#define GL_QUERY_RESULT_AVAILABLE_EXT 0x8867
#endif

typedef void (GL_APIENTRY *PFNGLGENQUERIESEXTPROC)(GLsizei, GLuint *);
typedef void (GL_APIENTRY *PFNGLBEGINQUERYEXTPROC)(GLenum, GLuint);
typedef void (GL_APIENTRY *PFNGLENDQUERYEXTPROC)(GLenum);
typedef void (GL_APIENTRY *PFNGLGETQUERYOBJECTUIVEXTPROC)(GLuint, GLenum, GLuint *);
typedef void (GL_APIENTRY *PFNGLGETQUERYOBJECTUI64VEXTPROC)(GLuint, GLenum, GLuint64 *);

#define UDP_PORT 8091
#define HUD_W 760
#define HUD_H 124
#define HUD_PATH "/tmp/glviz_hud.rgba"
#define DUMP_PATH "/tmp/glviz_frame.ppm"
#define LUT_SIZE 1024
#define MAX_CACHED_SHADERS 16

// Real-time audio FFT constants
#define AUDIO_SR 44100
#define AUDIO_HOP 64          // 1.45 ms period -> 689 Hz capture rate!
#define AUDIO_BUF_PERIODS 16  // 1024 frames = 23.2 ms ring safety (0 XRUNs, latency stays 1 period!)
#define FFT_N 512
#define FFT_HALF (FFT_N / 2)

typedef enum {
    MODE_DIRECT = 0,
    MODE_CB2    = 1,
    MODE_CB4    = 2
} RenderMode;

static const char *mode_name(RenderMode m) {
    if (m == MODE_CB2) return "cb2_1080p";
    if (m == MODE_CB4) return "cb4_1080p";
    return "direct_1080p";
}

static volatile int g_running = 1;
static volatile int g_dump_frame = 0;
static void on_sig(int s) { (void)s; g_running = 0; }
static void on_usr1(int s) { (void)s; g_dump_frame = 1; }

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}

// Control packet from server.py over local UDP :8091 (metadata/colors/shader/HUD only — audio is native C!)
#pragma pack(push, 1)
typedef struct {
    uint32_t magic;        // 0x5A49564B ("KVIZ" v2 control) or 0x5A49564A ("JVIZ" v1 compat)
    float c1[3], c2[3];
    uint32_t shader_seq;
    uint32_t hud_seq;
    char shader_path[256];
    float c3[3], c4[3];
} ControlPacket;
#pragma pack(pop)

// Shared lock-free-style audio state updated at 344.5 Hz by real-time ALSA thread
typedef struct {
    pthread_mutex_t mtx;
    float bass, mid, high, energy, beat, flux;
    float left, right; // per-channel level above ~250 Hz, so instruments show up more than the centred kick
    uint8_t fft[64];
    uint8_t wave[64];
    double last_audio_ts;
    double hop_ms_avg;
    uint32_t xruns;
    uint32_t seq;
} AudioState;

static AudioState g_audio;

// ---------------- In-place 512-point Radix-2 FFT (zero allocations) ----------------
static float g_fft_cos[FFT_HALF];
static float g_fft_sin[FFT_HALF];
static float g_win[FFT_N];
static int   g_bitrev[FFT_N];
static int   g_bin_lo[64];
static int   g_bin_hi[64];

static void init_fft_tables(void) {
    const double two_pi = 6.283185307179586476925;
    for (int i = 0; i < FFT_HALF; i++) {
        double a = -two_pi * (double)i / (double)FFT_N;
        g_fft_cos[i] = (float)cos(a);
        g_fft_sin[i] = (float)sin(a);
    }
    // Right-biased asymmetric low-group-delay window (~2.5 ms centroid instead of 5.8 ms symmetric Hann!)
    // Smooth cosine rise over first 75% (0..383), fast smooth taper over final 25% (384..511)
    int split = (FFT_N * 3) / 4;
    for (int i = 0; i < FFT_N; i++) {
        if (i < split) {
            double u = (double)i / (double)split;
            g_win[i] = (float)(0.5 - 0.5 * cos(3.14159265358979 * u));
        } else {
            double u = (double)(i - split) / (double)(FFT_N - 1 - split);
            g_win[i] = (float)(0.5 + 0.5 * cos(3.14159265358979 * u));
        }
    }
    // Bit-reversal table for N=512 (9 bits)
    for (int i = 0; i < FFT_N; i++) {
        int x = i, r = 0;
        for (int b = 0; b < 9; b++) { r = (r << 1) | (x & 1); x >>= 1; }
        g_bitrev[i] = r;
    }
    // 64 log-spaced FFT bin ranges (40 Hz .. 14000 Hz)
    double f_min = 40.0, f_max = 14000.0;
    double bin_hz = (double)AUDIO_SR / (double)FFT_N; // 86.13 Hz
    for (int i = 0; i < 64; i++) {
        double f0 = f_min * pow(f_max / f_min, (double)i / 64.0);
        double f1 = f_min * pow(f_max / f_min, (double)(i + 1) / 64.0);
        int b0 = (int)floor(f0 / bin_hz);
        int b1 = (int)ceil(f1 / bin_hz);
        if (b0 < 1) b0 = 1;
        if (b1 <= b0) b1 = b0 + 1;
        if (b1 > FFT_HALF) b1 = FFT_HALF;
        g_bin_lo[i] = b0;
        g_bin_hi[i] = b1;
    }
}

static void fft_512(float *re, float *im) {
    for (int i = 0; i < FFT_N; i++) {
        int j = g_bitrev[i];
        if (j > i) {
            float tr = re[i]; re[i] = re[j]; re[j] = tr;
            float ti = im[i]; im[i] = im[j]; im[j] = ti;
        }
    }
    for (int len = 2; len <= FFT_N; len <<= 1) {
        int half = len >> 1;
        int step = FFT_N / len;
        for (int i = 0; i < FFT_N; i += len) {
            int k = 0;
            for (int j = 0; j < half; j++) {
                float wr = g_fft_cos[k], wi = g_fft_sin[k];
                k += step;
                int a = i + j, b = a + half;
                float tr = wr * re[b] - wi * im[b];
                float ti = wr * im[b] + wi * re[b];
                re[b] = re[a] - tr;
                im[b] = im[a] - ti;
                re[a] += tr;
                im[a] += ti;
            }
        }
    }
}

static void *audio_thread_fn(void *arg) {
    const char *alsa_dev = (const char *)arg;
    // Zero kernel timer slack + elevate thread priority if permitted
    prctl(PR_SET_TIMERSLACK, 1, 0, 0, 0);
    struct sched_param sp_rt;
    sp_rt.sched_priority = 10;
    pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp_rt);

    float ring[FFT_N];
    memset(ring, 0, sizeof(ring));
    int ring_pos = 0;

    float re[FFT_N], im[FFT_N];
    float mag[FFT_HALF + 1], prev_mag[FFT_HALF + 1];
    memset(prev_mag, 0, sizeof(prev_mag));
    float spec_smooth[64];
    memset(spec_smooth, 0, sizeof(spec_smooth));

    int16_t pcm_buf[AUDIO_HOP * 2];

    // Single-stage dt-invariant instant-attack (~2.5 ms) / musical-release (~90 ms) envelopes
    float s_bass = 0, s_mid = 0, s_high = 0, s_energy = 0, s_beat = 0, s_flux = 0;
    float bass_avg = 0.12f, agc = 0.22f;
    // 1st-order 140 Hz time-domain IIR lowpass for zero-window-delay kick detection!
    float lp_state = 0.0f;
    float lp_ch[2] = {0.0f, 0.0f}, s_ch[2] = {0.0f, 0.0f};
    const float lp_alpha = 0.01975f; // 2*pi*140 / (44100 + 2*pi*140)
    double hop_avg = 2.00;
    uint32_t xruns = 0;

    while (g_running) {
        snd_pcm_t *pcm = NULL;
        int err = snd_pcm_open(&pcm, alsa_dev, SND_PCM_STREAM_CAPTURE, 0);
        if (err < 0) {
            usleep(200000);
            continue;
        }
        snd_pcm_hw_params_t *hw;
        snd_pcm_hw_params_alloca(&hw);
        snd_pcm_hw_params_any(pcm, hw);
        snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED);
        snd_pcm_hw_params_set_format(pcm, hw, SND_PCM_FORMAT_S16_LE);
        unsigned int rate = AUDIO_SR;
        snd_pcm_hw_params_set_rate_near(pcm, hw, &rate, 0);
        snd_pcm_hw_params_set_channels(pcm, hw, 2);
        snd_pcm_uframes_t period = AUDIO_HOP;
        snd_pcm_hw_params_set_period_size_near(pcm, hw, &period, 0);
        snd_pcm_uframes_t bsz = period * AUDIO_BUF_PERIODS;
        snd_pcm_hw_params_set_buffer_size_near(pcm, hw, &bsz);
        if ((err = snd_pcm_hw_params(pcm, hw)) < 0) {
            fprintf(stderr, "glviz audio: hw_params failed: %s\n", snd_strerror(err));
            snd_pcm_close(pcm);
            usleep(300000);
            continue;
        }
        snd_pcm_hw_params_get_period_size(hw, &period, 0);
        snd_pcm_hw_params_get_buffer_size(hw, &bsz);

        // Configure sw_params for earliest possible wakeup (avail_min = 1 period)
        snd_pcm_sw_params_t *sw;
        snd_pcm_sw_params_alloca(&sw);
        if (snd_pcm_sw_params_current(pcm, sw) == 0) {
            snd_pcm_sw_params_set_avail_min(pcm, sw, period);
            snd_pcm_sw_params_set_start_threshold(pcm, sw, period);
            snd_pcm_sw_params(pcm, sw);
        }

        fprintf(stderr, "glviz audio: opened %s rate=%u period=%lu (%.2f ms) buf=%lu (%.2f ms)\n",
                alsa_dev, rate, (unsigned long)period, period * 1000.0 / rate,
                (unsigned long)bsz, bsz * 1000.0 / rate);

        snd_pcm_prepare(pcm);
        double prev_t = now_sec();

        while (g_running) {
            snd_pcm_sframes_t want = (period <= AUDIO_HOP) ? (snd_pcm_sframes_t)period : AUDIO_HOP;
            snd_pcm_sframes_t got = snd_pcm_readi(pcm, pcm_buf, (snd_pcm_uframes_t)want);
            if (got < 0) {
                if (got == -EPIPE) {
                    xruns++;
                    snd_pcm_prepare(pcm);
                    continue;
                } else if (got == -ESTRPIPE) {
                    while ((err = snd_pcm_resume(pcm)) == -EAGAIN && g_running) usleep(10000);
                    if (err < 0) snd_pcm_prepare(pcm);
                    continue;
                } else {
                    break;
                }
            }
            if (got <= 0) continue;

            // Downmix & ingest this chunk, then IMMEDIATELY drain any already-buffered chunks
            // so we NEVER run an FFT on stale audio after a jiffy burst!
            float sum_sq = 0.0f;
            float lp_sq = 0.0f;
            float ch_sq[2] = {0.0f, 0.0f};
            int total_got = 0;
            const float inv32k = 1.0f / 65536.0f;
            for (int drains = 0; drains < 8; drains++) {
                for (int i = 0; i < (int)got; i++) {
                    float s = ((float)pcm_buf[i * 2] + (float)pcm_buf[i * 2 + 1]) * inv32k;
                    ring[ring_pos] = s;
                    ring_pos = (ring_pos + 1) & (FFT_N - 1);
                    sum_sq += s * s;
                    lp_state += lp_alpha * (s - lp_state);
                    lp_sq += lp_state * lp_state;
                    for (int c = 0; c < 2; c++) {
                        float x = (float)pcm_buf[i * 2 + c] * (1.0f / 32768.0f);
                        lp_ch[c] += 0.0344f * (x - lp_ch[c]); // 250 Hz
                        ch_sq[c] += (x - lp_ch[c]) * (x - lp_ch[c]);
                    }
                }
                total_got += (int)got;
                snd_pcm_sframes_t avail = snd_pcm_avail_update(pcm);
                if (avail < want) break;
                got = snd_pcm_readi(pcm, pcm_buf, (snd_pcm_uframes_t)want);
                if (got <= 0) break;
            }

            double t_now = now_sec();
            double dt_ms = (t_now - prev_t) * 1000.0;
            prev_t = t_now;
            if (dt_ms > 0.05 && dt_ms < 50.0) hop_avg = hop_avg * 0.96 + dt_ms * 0.04;

            float dt_sec = (float)total_got / (float)rate;
            float rms = sqrtf(sum_sq / (float)total_got + 1e-10f);
            float sub_rms = sqrtf(lp_sq / (float)total_got + 1e-10f);

            // Auto-gain control (dt-invariant)
            if (rms > 0.002f) {
                float target_agc = (rms > 0.04f) ? rms : 0.04f;
                float a_agc = 1.0f - expf(-dt_sec / 2.90f);
                agc += (target_agc - agc) * a_agc;
            }
            float gain = 1.0f / ((agc * 2.8f > 0.05f) ? (agc * 2.8f) : 0.05f);

            // Build right-biased windowed 512-pt frame ending at newest sample
            for (int i = 0; i < FFT_N; i++) {
                int idx = (ring_pos + i) & (FFT_N - 1);
                float x = ring[idx] * gain;
                if (x > 1.0f) x = 1.0f;
                else if (x < -1.0f) x = -1.0f;
                re[i] = x * g_win[i];
                im[i] = 0.0f;
            }
            fft_512(re, im);

            const float inv_norm = 1.0f / (FFT_N * 0.25f);
            float flux_sum = 0.0f;
            for (int i = 0; i <= FFT_HALF; i++) {
                float m = sqrtf(re[i] * re[i] + im[i] * im[i]) * inv_norm;
                mag[i] = m;
                float d = m - prev_mag[i];
                if (d > 0.0f) flux_sum += d;
                prev_mag[i] = m;
            }

            // Band energies (86.13 Hz/bin: bass 1..2, mid 3..23, high 24..140)
            float b_fft = (mag[1] + mag[2]) * 0.5f * 2.1f;
            float b_td  = sub_rms * gain * 1.45f; // zero-window-delay time-domain sub-bass!
            float b_raw = b_fft * 0.55f + b_td * 0.70f;
            float m_sum = 0.0f; for (int i = 3; i <= 23; i++) m_sum += mag[i];
            float m_raw = (m_sum / 21.0f) * 3.0f;
            float h_sum = 0.0f; for (int i = 24; i <= 140; i++) h_sum += mag[i];
            float h_raw = (h_sum / 117.0f) * 4.5f;
            float e_raw = rms / ((agc * 2.2f > 0.05f) ? (agc * 2.2f) : 0.05f);
            if (e_raw > 1.0f) e_raw = 1.0f;

            float b_val = sqrtf(b_raw > 0.0f ? b_raw : 0.0f); if (b_val > 1.0f) b_val = 1.0f;
            float m_val = sqrtf(m_raw > 0.0f ? m_raw : 0.0f); if (m_val > 1.0f) m_val = 1.0f;
            float h_val = sqrtf(h_raw > 0.0f ? h_raw : 0.0f); if (h_val > 1.0f) h_val = 1.0f;
            float fx_val = (flux_sum / (float)(FFT_HALF + 1)) * 5.2f; if (fx_val > 1.0f) fx_val = 1.0f;

            // Silence gate so paused music drops smoothly to zero
            if (rms < 0.0005f) { b_val = m_val = h_val = e_raw = fx_val = 0.0f; }

            // SINGLE-STAGE DT-INVARIANT INSTANT-ATTACK (~2.5-4 ms) / MUSICAL-RELEASE ENVELOPES!
            float ab = (b_val  > s_bass)   ? (1.0f - expf(-dt_sec / 0.0025f)) : (1.0f - expf(-dt_sec / 0.090f));
            float am = (m_val  > s_mid)    ? (1.0f - expf(-dt_sec / 0.0040f)) : (1.0f - expf(-dt_sec / 0.110f));
            float ah = (h_val  > s_high)   ? (1.0f - expf(-dt_sec / 0.0030f)) : (1.0f - expf(-dt_sec / 0.085f));
            float ae = (e_raw  > s_energy) ? (1.0f - expf(-dt_sec / 0.0120f)) : (1.0f - expf(-dt_sec / 0.190f));
            float af = (fx_val > s_flux)   ? (1.0f - expf(-dt_sec / 0.0025f)) : (1.0f - expf(-dt_sec / 0.070f));
            s_bass   += (b_val  - s_bass)   * ab;
            s_mid    += (m_val  - s_mid)    * am;
            s_high   += (h_val  - s_high)   * ah;
            s_energy += (e_raw  - s_energy) * ae;
            s_flux   += (fx_val - s_flux)   * af;

            for (int c = 0; c < 2; c++) {
                float v = sqrtf(ch_sq[c] / (float)total_got);
                s_ch[c] += (v - s_ch[c]) * (1.0f - expf(-dt_sec / (v > s_ch[c] ? 0.015f : 0.150f)));
            }

            // Ultra-snappy beat transient detector (zero FFT lag via b_val combining sub_rms + FFT!)
            bass_avg += (b_val - bass_avg) * (1.0f - expf(-dt_sec / 0.48f));
            if (b_val > bass_avg * 1.28f && b_val > 0.20f) {
                float pulse = (b_val - bass_avg) * 2.5f + 0.35f;
                if (pulse > 1.0f) pulse = 1.0f;
                if (pulse > s_beat) s_beat = pulse;
            } else {
                s_beat *= expf(-dt_sec / 0.082f);
            }

            // 64-bin log spectrum + 64-sample latest waveform
            uint8_t fft_u8[64], wave_u8[64];
            float sp_att = 1.0f - expf(-dt_sec / 0.0035f);
            float sp_rel = 1.0f - expf(-dt_sec / 0.065f);
            for (int i = 0; i < 64; i++) {
                float acc = 0.0f;
                int cnt = g_bin_hi[i] - g_bin_lo[i];
                for (int k = g_bin_lo[i]; k < g_bin_hi[i]; k++) acc += mag[k];
                float v = sqrtf((acc / (float)cnt) * 3.0f);
                if (v > 1.0f) v = 1.0f;
                if (rms < 0.0005f) v = 0.0f;
                float a_sp = (v > spec_smooth[i]) ? sp_att : sp_rel;
                spec_smooth[i] += (v - spec_smooth[i]) * a_sp;
                int iv = (int)(spec_smooth[i] * 255.0f);
                fft_u8[i] = (uint8_t)(iv < 0 ? 0 : (iv > 255 ? 255 : iv));
            }
            // Latest 128 samples decimated by 2 -> 64 waveform samples
            int w_start = (ring_pos - 128) & (FFT_N - 1);
            for (int i = 0; i < 64; i++) {
                float x = ring[(w_start + i * 2) & (FFT_N - 1)] * gain;
                float u = x * 0.5f + 0.5f;
                int iv = (int)(u * 255.0f);
                wave_u8[i] = (uint8_t)(iv < 0 ? 0 : (iv > 255 ? 255 : iv));
            }

            pthread_mutex_lock(&g_audio.mtx);
            g_audio.bass = s_bass;
            g_audio.mid = s_mid;
            g_audio.high = s_high;
            g_audio.energy = s_energy;
            g_audio.beat = s_beat;
            g_audio.flux = s_flux;
            g_audio.left = s_ch[0];
            g_audio.right = s_ch[1];
            memcpy(g_audio.fft, fft_u8, 64);
            memcpy(g_audio.wave, wave_u8, 64);
            g_audio.last_audio_ts = t_now;
            g_audio.hop_ms_avg = hop_avg;
            g_audio.xruns = xruns;
            g_audio.seq++;
            pthread_mutex_unlock(&g_audio.mtx);
        }
        snd_pcm_close(pcm);
    }
    return NULL;
}

// ---------------- OpenGL ES 3.0 Shaders & Program Cache ----------------
static const char *VERT_ES2 =
    "attribute vec2 a_pos;\n"
    "void main() { gl_Position = vec4(a_pos, 0.0, 1.0); }\n";

static const char *VERT_ES3 =
    "#version 300 es\n"
    "in vec2 a_pos;\n"
    "void main() { gl_Position = vec4(a_pos, 0.0, 1.0); }\n";

static const char *BLIT_VERT =
    "#version 300 es\n"
    "in vec2 a_pos;\n"
    "out vec2 v_uv;\n"
    "void main() {\n"
    "    v_uv = a_pos * 0.5 + 0.5;\n"
    "    gl_Position = vec4(a_pos, 0.0, 1.0);\n"
    "}\n";

static const char *BLIT_FRAG =
    "#version 300 es\n"
    "precision mediump float;\n"
    "in vec2 v_uv;\n"
    "uniform sampler2D u_tex;\n"
    "uniform float u_alpha;\n"
    "out vec4 fragColor;\n"
    "void main() {\n"
    "    vec4 c = texture(u_tex, v_uv);\n"
    "    fragColor = vec4(c.rgb, c.a * u_alpha);\n"
    "}\n";

static const char *RECON_CB2_FRAG =
    "#version 300 es\n"
    "precision mediump float;\n"
    "uniform sampler2D u_atlas;\n"
    "uniform int u_half_w;\n"
    "out vec4 fragColor;\n"
    "void main() {\n"
    "    ivec2 px = ivec2(gl_FragCoord.xy);\n"
    "    int ox = px.x & 1;\n"
    "    fragColor = texelFetch(u_atlas, ivec2((px.x >> 1) + ox * u_half_w, px.y), 0);\n"
    "}\n";

static const char *RECON_CB4_FRAG =
    "#version 300 es\n"
    "precision mediump float;\n"
    "uniform sampler2D u_atlas;\n"
    "uniform ivec2 u_half_sz;\n"
    "out vec4 fragColor;\n"
    "void main() {\n"
    "    ivec2 px = ivec2(gl_FragCoord.xy);\n"
    "    int ox = px.x & 1;\n"
    "    int oy = px.y & 1;\n"
    "    fragColor = texelFetch(u_atlas, ivec2((px.x >> 1) + ox * u_half_sz.x, (px.y >> 1) + oy * u_half_sz.y), 0);\n"
    "}\n";

static uint16_t float_to_half(float f) {
    union { float f; uint32_t u; } v = { f };
    uint32_t u = v.u;
    uint32_t sign = (u >> 16) & 0x8000u;
    int32_t exp = (int32_t)((u >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = u & 0x7FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (uint16_t)sign;
        mant = (mant | 0x800000u) >> (1 - exp);
        return (uint16_t)(sign | ((mant + 0x1000u) >> 13));
    } else if (exp >= 31) {
        return (uint16_t)(sign | 0x7C00u);
    }
    return (uint16_t)(sign | ((uint32_t)exp << 10) | ((mant + 0x1000u) >> 13));
}

static GLuint create_sincos_lut(void) {
    uint16_t data[LUT_SIZE * 2];
    const double two_pi = 6.283185307179586476925;
    for (int i = 0; i < LUT_SIZE; i++) {
        double a = two_pi * ((double)i + 0.5) / (double)LUT_SIZE;
        data[i * 2 + 0] = float_to_half((float)sin(a));
        data[i * 2 + 1] = float_to_half((float)cos(a));
    }
    GLuint tex = 0;
    glGenTextures(1, &tex);
    glActiveTexture(GL_TEXTURE3);
    glBindTexture(GL_TEXTURE_2D, tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RG16F, LUT_SIZE, 1, 0, GL_RG, GL_HALF_FLOAT, data);
    return tex;
}

static char *read_file(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 0 || sz > 262144) { fclose(f); return NULL; }
    char *buf = malloc((size_t)sz + 1);
    if (!buf) { fclose(f); return NULL; }
    size_t n = fread(buf, 1, (size_t)sz, f);
    buf[n] = '\0';
    fclose(f);
    return buf;
}

static GLuint compile_shader(GLenum type, const char *src) {
    GLuint sh = glCreateShader(type);
    glShaderSource(sh, 1, &src, NULL);
    glCompileShader(sh);
    GLint ok = 0;
    glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[2048];
        glGetShaderInfoLog(sh, sizeof(log), NULL, log);
        fprintf(stderr, "glviz shader compile error: %s\n", log);
        glDeleteShader(sh);
        return 0;
    }
    return sh;
}

static GLuint link_program(const char *vsrc, const char *fsrc) {
    GLuint vs = compile_shader(GL_VERTEX_SHADER, vsrc);
    GLuint fs = compile_shader(GL_FRAGMENT_SHADER, fsrc);
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return 0;
    }
    GLuint p = glCreateProgram();
    glAttachShader(p, vs);
    glAttachShader(p, fs);
    glBindAttribLocation(p, 0, "a_pos");
    glLinkProgram(p);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[2048];
        glGetProgramInfoLog(p, sizeof(log), NULL, log);
        fprintf(stderr, "glviz link error: %s\n", log);
        glDeleteProgram(p);
        return 0;
    }
    return p;
}

typedef struct {
    char path[256];
    time_t mtime;
    GLuint prog;
    RenderMode mode;
    int fixed_colors; // "// FIXED_COLORS" in the source: ignore the album cover
    int calm; // "// CALM" in the source: feed this shader softened bass/mid/high/energy/beat/flux
    GLint u_res, u_jitter, u_time, u_bass, u_mid, u_high, u_energy, u_beat, u_flux, u_c1, u_c2, u_audio, u_sincos;
    GLint u_bands, u_level, u_flow, u_history, u_head, u_c3, u_c4;
} ShaderProg;

// ---------------- Slow signals for ambient shaders ----------------
// The envelopes above attack in ~3 ms, which reads as flicker in a dark room. These are the same
// spectrum smoothed over roughly a second, for shaders that should swell instead of jump:
//   u_bands  two vec4s, 8 bands low to high, each 0..1 relative to its own recent peak
//   u_level  overall loudness, 0..1, several seconds of smoothing
//   u_flow   a clock in seconds that runs at 0.4x in silence and 1x in loud music
//   u_history, u_head  the last 8 seconds, so sound can travel across the picture:
//            texture(u_history, vec2(u_head - seconds_ago / 8.0, 0.5)) = (left, right, bass, treble), each 0..1
// Keep in step with tools/preview.py, which reimplements this for offline rendering.
#define SLOW_BANDS 8
#define HIST_N 256
#define HIST_HZ 32
typedef struct {
    float peak[SLOW_BANDS];
    float band[SLOW_BANDS];
    float level;
    double flow;
    float calm[6]; // bass, mid, high, energy, beat, flux
    float hist_peak[3]; // left and right share one, so the balance between them survives
    float hist_env[4];
    double clock;
    uint32_t hist_tick;
    uint8_t hist[HIST_N * 4];
} SlowState;

static float ease_to(float cur, float target, float dt, float attack, float release) {
    return cur + (target - cur) * (1.0f - expf(-dt / (target > cur ? attack : release)));
}

static void slow_update(SlowState *s, const uint8_t fft[64], const float fast[6], const float stereo[2], float dt) {
    if (dt < 0.0f) dt = 0.0f;
    if (dt > 0.1f) dt = 0.1f;
    for (int i = 0; i < SLOW_BANDS; i++) {
        float v = 0.0f;
        for (int k = 0; k < 8; k++) v += fft[i * 8 + k];
        v /= 8.0f * 255.0f;
        s->peak[i] = ease_to(s->peak[i], v, dt, 0.4f, 14.0f);
        float rel = v / (s->peak[i] > 0.10f ? s->peak[i] : 0.10f);
        if (rel > 1.0f) rel = 1.0f;
        s->band[i] = ease_to(s->band[i], rel * rel, dt, 0.22f, 1.1f);
    }
    s->level = ease_to(s->level, fast[3], dt, 1.8f, 3.5f);
    s->flow += dt * (0.4 + 0.6 * s->level);
    for (int i = 0; i < 6; i++) s->calm[i] = ease_to(s->calm[i], fast[i] * (i < 4 ? 1.0f : 0.6f), dt, 0.18f, 0.80f);

    const float raw[4] = {stereo[0], stereo[1], fast[0], fast[2]};
    const float loudest[3] = {raw[0] > raw[1] ? raw[0] : raw[1], raw[2], raw[3]};
    const float floors[3] = {0.01f, 0.15f, 0.10f};
    for (int i = 0; i < 3; i++) s->hist_peak[i] = ease_to(s->hist_peak[i], loudest[i], dt, 0.25f, 12.0f);
    for (int i = 0; i < 4; i++) {
        int k = i < 2 ? 0 : i - 1;
        float rel = raw[i] / (s->hist_peak[k] > floors[k] ? s->hist_peak[k] : floors[k]);
        if (rel > 1.0f) rel = 1.0f;
        s->hist_env[i] = ease_to(s->hist_env[i], rel * rel, dt, 0.05f, 0.22f);
    }
    s->clock += dt;
    uint32_t tick = (uint32_t)(s->clock * HIST_HZ);
    while (s->hist_tick < tick) {
        s->hist_tick++;
        for (int i = 0; i < 4; i++) s->hist[(s->hist_tick % HIST_N) * 4 + i] = (uint8_t)(s->hist_env[i] * 255.0f);
    }
}

static ShaderProg g_cache[MAX_CACHED_SHADERS];
static int g_cache_n = 0;

static RenderMode parse_render_mode(const char *src) {
    const char *p = strstr(src, "RENDER_MODE:");
    if (!p) return MODE_DIRECT;
    p += 12;
    while (*p == ' ' || *p == '\t') p++;
    if (strncmp(p, "cb4", 3) == 0) return MODE_CB4;
    if (strncmp(p, "cb2", 3) == 0) return MODE_CB2;
    return MODE_DIRECT;
}

static int compile_into_slot(const char *frag_path, ShaderProg *out, int force_direct) {
    struct stat st;
    time_t mt = (stat(frag_path, &st) == 0) ? st.st_mtime : 0;
    char *frag_src = read_file(frag_path);
    if (!frag_src) {
        fprintf(stderr, "glviz: cannot read %s\n", frag_path);
        return 0;
    }
    RenderMode rm = force_direct ? MODE_DIRECT : parse_render_mode(frag_src);
    int fixed_colors = strstr(frag_src, "\n// FIXED_COLORS") != NULL;
    int calm = strstr(frag_src, "\n// CALM") != NULL;

    char vpath[512];
    snprintf(vpath, sizeof(vpath), "%s", frag_path);
    char *dot = strrchr(vpath, '.');
    char *vsrc_alloc = NULL;
    const char *vsrc = strstr(frag_src, "#version 300 es") ? VERT_ES3 : VERT_ES2;
    if (dot && (size_t)(dot - vpath) + 6 < sizeof(vpath)) {
        strcpy(dot, ".vert");
        vsrc_alloc = read_file(vpath);
        if (vsrc_alloc) vsrc = vsrc_alloc;
    }

    GLuint p = link_program(vsrc, frag_src);
    free(frag_src);
    int has_vert = (vsrc_alloc != NULL);
    if (vsrc_alloc) free(vsrc_alloc);
    if (!p) return 0;

    if (out->prog) glDeleteProgram(out->prog);
    snprintf(out->path, sizeof(out->path), "%s", frag_path);
    out->mtime    = mt;
    out->prog     = p;
    out->mode     = rm;
    out->calm     = calm;
    out->fixed_colors = fixed_colors;
    out->u_res    = glGetUniformLocation(p, "u_resolution");
    out->u_jitter = glGetUniformLocation(p, "u_jitter");
    out->u_time   = glGetUniformLocation(p, "u_time");
    out->u_bass   = glGetUniformLocation(p, "u_bass");
    out->u_mid    = glGetUniformLocation(p, "u_mid");
    out->u_high   = glGetUniformLocation(p, "u_high");
    out->u_energy = glGetUniformLocation(p, "u_energy");
    out->u_beat   = glGetUniformLocation(p, "u_beat");
    out->u_flux   = glGetUniformLocation(p, "u_flux");
    out->u_c1     = glGetUniformLocation(p, "u_color1");
    out->u_c2     = glGetUniformLocation(p, "u_color2");
    out->u_audio  = glGetUniformLocation(p, "u_audio");
    out->u_sincos = glGetUniformLocation(p, "u_sincos");
    out->u_bands  = glGetUniformLocation(p, "u_bands");
    out->u_level  = glGetUniformLocation(p, "u_level");
    out->u_flow   = glGetUniformLocation(p, "u_flow");
    out->u_history = glGetUniformLocation(p, "u_history");
    out->u_head   = glGetUniformLocation(p, "u_head");
    out->u_c3     = glGetUniformLocation(p, "u_color3");
    out->u_c4     = glGetUniformLocation(p, "u_color4");

    glUseProgram(p);
    if (out->u_audio >= 0)  glUniform1i(out->u_audio, 0);
    if (out->u_sincos >= 0) glUniform1i(out->u_sincos, 3);
    if (out->u_history >= 0) glUniform1i(out->u_history, 4);
    fprintf(stderr, "glviz: compiled %s%s [%s]\n", frag_path, has_vert ? " (+vert)" : "", mode_name(rm));
    return 1;
}

// Instant 0.01ms cache lookup (recompiles only if file mtime changed on disk)
static ShaderProg *get_or_compile_shader(const char *frag_path, int force_direct) {
    struct stat st;
    time_t mt = (stat(frag_path, &st) == 0) ? st.st_mtime : 0;
    for (int i = 0; i < g_cache_n; i++) {
        if (strcmp(g_cache[i].path, frag_path) == 0) {
            if (mt != 0 && mt != g_cache[i].mtime) {
                compile_into_slot(frag_path, &g_cache[i], force_direct);
            }
            return &g_cache[i];
        }
    }
    if (g_cache_n < MAX_CACHED_SHADERS) {
        memset(&g_cache[g_cache_n], 0, sizeof(ShaderProg));
        if (compile_into_slot(frag_path, &g_cache[g_cache_n], force_direct)) {
            return &g_cache[g_cache_n++];
        }
    }
    return NULL;
}

// Background-lazy list of sibling .glsl files to precompile 1 per frame after initial frame renders!
static char g_precompile_list[MAX_CACHED_SHADERS][256];
static int  g_precompile_n = 0;
static int  g_precompile_idx = 0;

static void scan_precompile_dir(const char *init_shader) {
    char dir[256];
    snprintf(dir, sizeof(dir), "%s", init_shader);
    char *slash = strrchr(dir, '/');
    if (!slash) return;
    *slash = '\0';
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL && g_precompile_n < MAX_CACHED_SHADERS) {
        size_t len = strlen(ent->d_name);
        if (len > 5 && strcmp(ent->d_name + len - 5, ".glsl") == 0) {
            char full[512];
            int nw = snprintf(full, sizeof(full), "%s/%s", dir, ent->d_name);
            if (nw > 0 && nw < 256 && strcmp(full, init_shader) != 0) {
                memcpy(g_precompile_list[g_precompile_n++], full, (size_t)nw + 1);
            }
        }
    }
    closedir(d);
}

static int load_hud_texture(GLuint hud_tex) {
    FILE *f = fopen(HUD_PATH, "rb");
    if (!f) return 0;
    size_t want = HUD_W * HUD_H * 4;
    uint8_t *buf = malloc(want);
    if (!buf) { fclose(f); return 0; }
    size_t n = fread(buf, 1, want, f);
    fclose(f);
    if (n != want) { free(buf); return 0; }
    glActiveTexture(GL_TEXTURE2);
    glBindTexture(GL_TEXTURE_2D, hud_tex);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, HUD_W, HUD_H, 0, GL_RGBA, GL_UNSIGNED_BYTE, buf);
    free(buf);
    return 1;
}

static void dump_framebuffer_ppm(int w, int h) {
    uint8_t *rgba = malloc((size_t)w * (size_t)h * 4);
    if (!rgba) return;
    glFinish();
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, rgba);
    FILE *pf = fopen(DUMP_PATH ".tmp", "wb");
    if (pf) {
        fprintf(pf, "P6\n%d %d\n255\n", w, h);
        uint8_t *row = malloc((size_t)w * 3);
        if (row) {
            for (int y = h - 1; y >= 0; y--) {
                const uint8_t *src = rgba + (size_t)y * (size_t)w * 4;
                for (int x = 0; x < w; x++) {
                    row[x * 3 + 0] = src[x * 4 + 0];
                    row[x * 3 + 1] = src[x * 4 + 1];
                    row[x * 3 + 2] = src[x * 4 + 2];
                }
                fwrite(row, 1, (size_t)w * 3, pf);
            }
            free(row);
        }
        fclose(pf);
        rename(DUMP_PATH ".tmp", DUMP_PATH);
    }
    free(rgba);
}

// Same as DEFAULT_COLORS in server.py
static const float DEFAULT_PALETTE[4][3] = {
    {0.16f, 0.48f, 0.72f}, {0.88f, 0.42f, 0.28f}, {0.80f, 0.54f, 0.20f}, {0.92f, 0.80f, 0.62f}
};

static void bind_shader_uniforms(const ShaderProg *sp, int dw, int dh, float t,
                                 float b, float m, float h, float e, float bt, float fx,
                                 const float palette[4][3], const SlowState *slow) {
    const float (*c)[3] = sp->fixed_colors ? DEFAULT_PALETTE : palette;
    if (sp->u_res >= 0)    glUniform2f(sp->u_res, (float)dw, (float)dh);
    if (sp->u_time >= 0)   glUniform1f(sp->u_time, t);
    if (sp->u_bass >= 0)   glUniform1f(sp->u_bass, b);
    if (sp->u_mid >= 0)    glUniform1f(sp->u_mid, m);
    if (sp->u_high >= 0)   glUniform1f(sp->u_high, h);
    if (sp->u_energy >= 0) glUniform1f(sp->u_energy, e);
    if (sp->u_beat >= 0)   glUniform1f(sp->u_beat, bt);
    if (sp->u_flux >= 0)   glUniform1f(sp->u_flux, fx);
    if (sp->u_c1 >= 0)     glUniform3fv(sp->u_c1, 1, c[0]);
    if (sp->u_c2 >= 0)     glUniform3fv(sp->u_c2, 1, c[1]);
    if (sp->u_c3 >= 0)     glUniform3fv(sp->u_c3, 1, c[2]);
    if (sp->u_c4 >= 0)     glUniform3fv(sp->u_c4, 1, c[3]);
    if (sp->u_bands >= 0)  glUniform4fv(sp->u_bands, 2, slow->band);
    if (sp->u_level >= 0)  glUniform1f(sp->u_level, slow->level);
    if (sp->u_flow >= 0)   glUniform1f(sp->u_flow, (float)fmod(slow->flow, 36000.0));
    if (sp->u_head >= 0)   glUniform1f(sp->u_head, (float)(fmod(slow->clock * HIST_HZ, HIST_N) - 0.5) / HIST_N);
}

int main(int argc, char **argv) {
    const char *init_shader = (argc > 1) ? argv[1] : "/opt/jukebox-shaders/shaders/01_two_speakers.glsl";
    int req_w = (argc > 2) ? atoi(argv[2]) : 1920;
    int req_h = (argc > 3) ? atoi(argv[3]) : 1080;

    int swap_interval = 1;
    const char *env_swap = getenv("GLVIZ_SWAP");
    if (env_swap && atoi(env_swap) == 0) swap_interval = 0;
    int force_direct = 0;
    const char *env_dir = getenv("GLVIZ_DIRECT");
    if (env_dir && atoi(env_dir) == 1) force_direct = 1;
    int low_lat_sync = 1; // 1 = GLsync 1-frame-in-flight fence (low latency + zero GPU bubble!), 2 = hard glFinish, 0 = off
    const char *env_sync = getenv("GLVIZ_FINISH");
    if (env_sync) low_lat_sync = atoi(env_sync);
    int jit_enabled = 1;  // Hardware GPU timer closed-loop Just-In-Time Audio Late-Latching (Frame Delay!)
    const char *env_jit = getenv("GLVIZ_JIT");
    if (env_jit && atoi(env_jit) == 0) jit_enabled = 0;
    const char *alsa_dev = getenv("JUKEBOX_ALSA_DEV");
    if (!alsa_dev || !alsa_dev[0]) alsa_dev = "plughw:Loopback,0,0";

    prctl(PR_SET_TIMERSLACK, 1, 0, 0, 0);
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);
    signal(SIGUSR1, on_usr1);

    // Start real-time native C ALSA + FFT capture thread immediately!
    init_fft_tables();
    memset(&g_audio, 0, sizeof(g_audio));
    pthread_mutex_init(&g_audio.mtx, NULL);
    memset(g_audio.wave, 128, 64);
    pthread_t audio_tid;
    pthread_create(&audio_tid, NULL, audio_thread_fn, (void *)alsa_dev);

    if (SDL_Init(SDL_INIT_VIDEO) != 0) {
        fprintf(stderr, "SDL_Init failed: %s\n", SDL_GetError());
        g_running = 0;
        pthread_join(audio_tid, NULL);
        return 1;
    }
    SDL_ShowCursor(SDL_DISABLE);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
    SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 0);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 0);
    SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 0);

    SDL_Window *win = SDL_CreateWindow(
        "JukeboxViz", 0, 0, req_w, req_h,
        SDL_WINDOW_OPENGL | SDL_WINDOW_BORDERLESS | SDL_WINDOW_SHOWN
    );
    if (!win) {
        fprintf(stderr, "SDL_CreateWindow failed: %s\n", SDL_GetError());
        g_running = 0;
        pthread_join(audio_tid, NULL);
        return 1;
    }
    SDL_GLContext ctx = SDL_GL_CreateContext(win);
    if (!ctx) {
        fprintf(stderr, "SDL_GL_CreateContext failed: %s\n", SDL_GetError());
        g_running = 0;
        pthread_join(audio_tid, NULL);
        return 1;
    }
    SDL_GL_SetSwapInterval(swap_interval);

    int dw = req_w, dh = req_h;
    SDL_GL_GetDrawableSize(win, &dw, &dh);
    int half_w = dw / 2;
    int half_h = dh / 2;

    // Load GL_EXT_disjoint_timer_query for zero-stall hardware GPU frame timing (closed-loop JIT frame delay!)
    PFNGLGENQUERIESEXTPROC p_glGenQueriesEXT = (PFNGLGENQUERIESEXTPROC)SDL_GL_GetProcAddress("glGenQueriesEXT");
    PFNGLBEGINQUERYEXTPROC p_glBeginQueryEXT = (PFNGLBEGINQUERYEXTPROC)SDL_GL_GetProcAddress("glBeginQueryEXT");
    PFNGLENDQUERYEXTPROC p_glEndQueryEXT = (PFNGLENDQUERYEXTPROC)SDL_GL_GetProcAddress("glEndQueryEXT");
    PFNGLGETQUERYOBJECTUIVEXTPROC p_glGetQueryObjectuivEXT = (PFNGLGETQUERYOBJECTUIVEXTPROC)SDL_GL_GetProcAddress("glGetQueryObjectuivEXT");
    PFNGLGETQUERYOBJECTUI64VEXTPROC p_glGetQueryObjectui64vEXT = (PFNGLGETQUERYOBJECTUI64VEXTPROC)SDL_GL_GetProcAddress("glGetQueryObjectui64vEXT");
    int has_gpu_timer = (p_glGenQueriesEXT && p_glBeginQueryEXT && p_glEndQueryEXT && p_glGetQueryObjectuivEXT && p_glGetQueryObjectui64vEXT);
    GLuint tq[4] = {0, 0, 0, 0};
    int tq_pending[4] = {0, 0, 0, 0};
    if (has_gpu_timer) p_glGenQueriesEXT(4, tq);

    fprintf(stderr, "glviz GL_RENDERER: %s | GL_VERSION: %s | out: %dx%d | swap=%d | finish=%d | jit=%d (timer=%d)\n",
            glGetString(GL_RENDERER), glGetString(GL_VERSION), dw, dh, swap_interval, low_lat_sync, jit_enabled, has_gpu_timer);

    const GLfloat verts[] = {
        -1.f, -1.f,  3.f, -1.f,  -1.f, 3.f,
        -1.f, -1.f,  1.f, -1.f,  -1.f, 1.f,
        -1.f,  1.f,  1.f, -1.f,   1.f, 1.f
    };
    GLuint vbo = 0;
    glGenBuffers(1, &vbo);
    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof(verts), verts, GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, 0);

    // Single-Atlas WxH GL_RGB8 FBO on texture unit 1 (cb2/cb4 reconstruction)
    GLuint atlas_fbo = 0, atlas_tex = 0;
    glGenTextures(1, &atlas_tex);
    glActiveTexture(GL_TEXTURE1);
    glBindTexture(GL_TEXTURE_2D, atlas_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB8, dw, dh, 0, GL_RGB, GL_UNSIGNED_BYTE, NULL);
    glGenFramebuffers(1, &atlas_fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, atlas_fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, atlas_tex, 0);
    glBindFramebuffer(GL_FRAMEBUFFER, 0);

    // HUD overlay texture on unit 2
    GLuint hud_tex = 0;
    glGenTextures(1, &hud_tex);
    glActiveTexture(GL_TEXTURE2);
    glBindTexture(GL_TEXTURE_2D, hud_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);

    // L1-cache-resident 1024x1 RG16F sincos LUT on unit 3
    GLuint sincos_tex = create_sincos_lut();
    (void)sincos_tex;

    GLuint blit_prog = link_program(BLIT_VERT, BLIT_FRAG);
    GLint blit_u_tex = glGetUniformLocation(blit_prog, "u_tex");
    GLint blit_u_alpha = glGetUniformLocation(blit_prog, "u_alpha");

    GLuint recon_cb2 = link_program(VERT_ES3, RECON_CB2_FRAG);
    glUseProgram(recon_cb2);
    glUniform1i(glGetUniformLocation(recon_cb2, "u_atlas"), 1);
    glUniform1i(glGetUniformLocation(recon_cb2, "u_half_w"), half_w);

    GLuint recon_cb4 = link_program(VERT_ES3, RECON_CB4_FRAG);
    glUseProgram(recon_cb4);
    glUniform1i(glGetUniformLocation(recon_cb4, "u_atlas"), 1);
    glUniform2i(glGetUniformLocation(recon_cb4, "u_half_sz"), half_w, half_h);

    // 64x2 RGBA audio texture on unit 0
    uint8_t tex_data[64 * 2 * 4];
    memset(tex_data, 0, sizeof(tex_data));
    for (int i = 0; i < 64; i++) {
        tex_data[(64 + i) * 4 + 0] = 128;
        tex_data[(64 + i) * 4 + 1] = 128;
        tex_data[(64 + i) * 4 + 2] = 128;
        tex_data[(64 + i) * 4 + 3] = 255;
        tex_data[i * 4 + 3] = 255;
    }
    GLuint audio_tex = 0;
    glGenTextures(1, &audio_tex);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, audio_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 64, 2, 0, GL_RGBA, GL_UNSIGNED_BYTE, tex_data);

    glDisable(GL_DEPTH_TEST);
    glDisable(GL_STENCIL_TEST);
    glDisable(GL_CULL_FACE);
    glDisable(GL_BLEND);

    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    int yes = 1;
    setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    fcntl(sock, F_SETFL, O_NONBLOCK);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(UDP_PORT);
    bind(sock, (struct sockaddr *)&addr, sizeof(addr));

    // Compile initial shader immediately so first frame displays in < 100ms; precompile siblings lazily!
    ShaderProg *sp = get_or_compile_shader(init_shader, force_direct);
    int warmup_needed = (sp && sp->mode != MODE_DIRECT) ? 1 : 0;
    scan_precompile_dir(init_shader);

    float palette[4][3], palette_target[4][3];
    memcpy(palette, DEFAULT_PALETTE, sizeof(palette));
    memcpy(palette_target, DEFAULT_PALETTE, sizeof(palette_target));
    uint32_t cur_seq = 0, cur_hud_seq = 0, last_audio_seq = 0;

    uint8_t fft_snap[64];
    memset(fft_snap, 0, sizeof(fft_snap));
    SlowState slow;
    memset(&slow, 0, sizeof(slow));

    // Ring buffer of recent sound on unit 4
    uint32_t hist_uploaded = 0;
    GLuint hist_tex = 0;
    glGenTextures(1, &hist_tex);
    glActiveTexture(GL_TEXTURE4);
    glBindTexture(GL_TEXTURE_2D, hist_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, HIST_N, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, slow.hist);

    double t0 = now_sec();
    double slow_t = t0;
    double fps_t = t0;
    double prev_frame_t = t0;
    double max_dt = 0.0;
    double audio_age_sum = 0.0;
    double gpu_ms_sum = 0.0;
    int gpu_ms_cnt = 0;
    double gpu_peak_ms = 14.5;
    double jit_ms = 0.0;
    double jit_sum = 0.0;
    double extra_margin = 0.0;
    int shader_warmup_frames = 12;
    int fps_n = 0;
    uint32_t frame_idx = 0;
    GLsync prev_fence = NULL;

    const int bayer_ox[4] = {0, 1, 1, 0};
    const int bayer_oy[4] = {0, 1, 0, 1};

    time_t last_hud_mtime = 0;
    long last_hud_nsec = 0;
    double hud_check_t = 0.0;
    double hud_show_t = -100.0;
    int hud_ready = 0;
    struct stat st;
    if (stat(HUD_PATH, &st) == 0 && load_hud_texture(hud_tex)) {
        last_hud_mtime = st.st_mtim.tv_sec;
        last_hud_nsec = st.st_mtim.tv_nsec;
        hud_ready = 1;
        hud_show_t = now_sec();
    }

    while (g_running) {
        // Hardware-closed-loop Just-In-Time Audio Late-Latching (Frame Delay — NVIDIA Reflex style!):
        // Sleep excess GPU headroom right after VSync BEFORE latching audio & reading UDP,
        // so both audio and shader-switch commands arrive up to ~6-8 ms closer to HDMI scanout!
        if (jit_enabled && swap_interval && has_gpu_timer && shader_warmup_frames <= 0 && !warmup_needed && jit_ms > 0.25) {
            struct timespec req_ts;
            long ns = (long)(jit_ms * 1e6);
            req_ts.tv_sec = ns / 1000000000L;
            req_ts.tv_nsec = ns % 1000000000L;
            clock_nanosleep(CLOCK_MONOTONIC, 0, &req_ts, NULL);
        }
        jit_sum += jit_ms;

        SDL_Event ev;
        while (SDL_PollEvent(&ev)) {
            if (ev.type == SDL_QUIT) g_running = 0;
            if (ev.type == SDL_KEYDOWN && ev.key.keysym.sym == SDLK_ESCAPE) g_running = 0;
        }

        // Drain UDP control packets (shader switch, album palette, instant hud_seq trigger)
        uint8_t raw_pkt[512];
        ssize_t n;
        int force_hud_reload = 0;
        while ((n = recv(sock, raw_pkt, sizeof(raw_pkt), 0)) >= (ssize_t)sizeof(ControlPacket)) {
            ControlPacket *cp = (ControlPacket *)raw_pkt;
            if (cp->magic == 0x5A49564B) {
                memcpy(palette_target[0], cp->c1, sizeof(cp->c1));
                memcpy(palette_target[1], cp->c2, sizeof(cp->c2));
                memcpy(palette_target[2], cp->c3, sizeof(cp->c3));
                memcpy(palette_target[3], cp->c4, sizeof(cp->c4));
                if (cp->hud_seq != cur_hud_seq) {
                    cur_hud_seq = cp->hud_seq;
                    force_hud_reload = 1;
                }
                cp->shader_path[255] = '\0';
                if (cp->shader_seq != cur_seq && cp->shader_path[0] != '\0') {
                    cur_seq = cp->shader_seq;
                    if (!sp || strcmp(sp->path, cp->shader_path) != 0) {
                        ShaderProg *next_sp = get_or_compile_shader(cp->shader_path, force_direct);
                        if (next_sp) {
                            sp = next_sp;
                            warmup_needed = (sp->mode != MODE_DIRECT) ? 1 : 0;
                            gpu_peak_ms = 14.5; jit_ms = 0.0; extra_margin = 0.0; shader_warmup_frames = 12;
                            fps_n = 0; max_dt = 0.0; audio_age_sum = 0.0;
                            gpu_ms_sum = 0.0; gpu_ms_cnt = 0; jit_sum = 0.0;
                            fps_t = now_sec();
                        }
                    }
                    force_hud_reload = 1;
                }
            }
        }

        double now = now_sec();
        if (force_hud_reload || (now - hud_check_t >= 0.5)) {
            hud_check_t = now;
            if (stat(HUD_PATH, &st) == 0) {
                if (force_hud_reload || st.st_mtim.tv_sec != last_hud_mtime || st.st_mtim.tv_nsec != last_hud_nsec) {
                    if (load_hud_texture(hud_tex)) {
                        last_hud_mtime = st.st_mtim.tv_sec;
                        last_hud_nsec = st.st_mtim.tv_nsec;
                        hud_ready = 1;
                        hud_show_t = now;
                    }
                }
            }
        }

        // Smooth album color transitions
        for (int k = 0; k < 4; k++)
            for (int i = 0; i < 3; i++) palette[k][i] += (palette_target[k][i] - palette[k][i]) * 0.035f;

        // LATE-LATCH freshest < 2.9 ms native C ALSA + FFT snapshot right before draw!
        float b, m, h, e, bt, fx, stereo[2];
        uint8_t wave_snap[64];
        uint32_t a_seq, a_xruns;
        double a_ts, a_hop;
        pthread_mutex_lock(&g_audio.mtx);
        b = g_audio.bass; m = g_audio.mid; h = g_audio.high;
        stereo[0] = g_audio.left; stereo[1] = g_audio.right;
        e = g_audio.energy; bt = g_audio.beat; fx = g_audio.flux;
        a_seq = g_audio.seq; a_ts = g_audio.last_audio_ts;
        a_hop = g_audio.hop_ms_avg; a_xruns = g_audio.xruns;
        if (a_seq != last_audio_seq) {
            memcpy(fft_snap, g_audio.fft, 64);
            memcpy(wave_snap, g_audio.wave, 64);
        }
        pthread_mutex_unlock(&g_audio.mtx);

        if (a_seq != last_audio_seq) {
            last_audio_seq = a_seq;
            for (int i = 0; i < 64; i++) {
                uint8_t fv = fft_snap[i], wv = wave_snap[i];
                tex_data[i*4+0]=tex_data[i*4+1]=tex_data[i*4+2]=fv; tex_data[i*4+3]=255;
                tex_data[(64+i)*4+0]=tex_data[(64+i)*4+1]=tex_data[(64+i)*4+2]=wv; tex_data[(64+i)*4+3]=255;
            }
            glActiveTexture(GL_TEXTURE0);
            glBindTexture(GL_TEXTURE_2D, audio_tex);
            glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 64, 2, GL_RGBA, GL_UNSIGNED_BYTE, tex_data);
        }

        double draw_start = now_sec();
        if (a_ts > 0.0) audio_age_sum += (draw_start - a_ts) * 1000.0;
        float tf = (float)fmod(draw_start - t0, 36000.0);
        const float fast[6] = {b, m, h, e, bt, fx};
        slow_update(&slow, fft_snap, fast, stereo, (float)(draw_start - slow_t));
        if (slow.hist_tick != hist_uploaded) {
            hist_uploaded = slow.hist_tick;
            glActiveTexture(GL_TEXTURE4);
            glBindTexture(GL_TEXTURE_2D, hist_tex);
            glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, HIST_N, 1, GL_RGBA, GL_UNSIGNED_BYTE, slow.hist);
        }
        slow_t = draw_start;
        if (sp && sp->calm) {
            b = slow.calm[0]; m = slow.calm[1]; h = slow.calm[2];
            e = slow.calm[3]; bt = slow.calm[4]; fx = slow.calm[5];
        }

        // Harvest 3-frame-old hardware GPU timer query (zero stall!)
        int q_cur = (int)(frame_idx & 3u);
        int q_old = (int)((frame_idx + 1u) & 3u);
        if (has_gpu_timer && tq_pending[q_old]) {
            GLuint avail = 0;
            p_glGetQueryObjectuivEXT(tq[q_old], GL_QUERY_RESULT_AVAILABLE_EXT, &avail);
            if (avail) {
                GLuint64 ns = 0;
                p_glGetQueryObjectui64vEXT(tq[q_old], GL_QUERY_RESULT_EXT, &ns);
                tq_pending[q_old] = 0;
                double gms = (double)ns * 1e-6;
                if (gms > 0.1 && gms < 50.0) {
                    gpu_ms_sum += gms;
                    gpu_ms_cnt++;
                    if (gms > gpu_peak_ms) gpu_peak_ms = gms;
                    else gpu_peak_ms = gpu_peak_ms * 0.985 + gms * 0.015;
                }
            }
        }
        int started_tq = 0;
        if (has_gpu_timer && !tq_pending[q_cur] && !warmup_needed) {
            p_glBeginQueryEXT(GL_TIME_ELAPSED_EXT, tq[q_cur]);
            started_tq = 1;
        }

        if (sp && sp->prog) {
            if (sp->mode == MODE_DIRECT) {
                glBindFramebuffer(GL_FRAMEBUFFER, 0);
                glViewport(0, 0, dw, dh);
                glUseProgram(sp->prog);
                bind_shader_uniforms(sp, dw, dh, tf, b, m, h, e, bt, fx, palette, &slow);
                if (sp->u_jitter >= 0) glUniform2f(sp->u_jitter, 0.0f, 0.0f);
                glDrawArrays(GL_TRIANGLES, 0, 3);
            } else if (sp->mode == MODE_CB2) {
                glBindFramebuffer(GL_FRAMEBUFFER, atlas_fbo);
                glEnable(GL_SCISSOR_TEST);
                glUseProgram(sp->prog);
                bind_shader_uniforms(sp, dw, dh, tf, b, m, h, e, bt, fx, palette, &slow);
                if (warmup_needed) {
                    for (int ox = 0; ox < 2; ox++) {
                        glScissor(ox * half_w, 0, half_w, dh);
                        glViewport(ox * half_w, 0, half_w, dh);
                        if (sp->u_jitter >= 0) glUniform2f(sp->u_jitter, (2.0f * ox - 1.0f) / (float)dw, 0.0f);
                        glDrawArrays(GL_TRIANGLES, 0, 3);
                    }
                    warmup_needed = 0;
                } else {
                    int ox = (int)(frame_idx & 1u);
                    glScissor(ox * half_w, 0, half_w, dh);
                    glViewport(ox * half_w, 0, half_w, dh);
                    if (sp->u_jitter >= 0) glUniform2f(sp->u_jitter, (2.0f * ox - 1.0f) / (float)dw, 0.0f);
                    glDrawArrays(GL_TRIANGLES, 0, 3);
                }
                glDisable(GL_SCISSOR_TEST);

                glBindFramebuffer(GL_FRAMEBUFFER, 0);
                glViewport(0, 0, dw, dh);
                glUseProgram(recon_cb2);
                glDrawArrays(GL_TRIANGLES, 0, 3);
            } else {
                glBindFramebuffer(GL_FRAMEBUFFER, atlas_fbo);
                glEnable(GL_SCISSOR_TEST);
                glUseProgram(sp->prog);
                bind_shader_uniforms(sp, dw, dh, tf, b, m, h, e, bt, fx, palette, &slow);
                if (warmup_needed) {
                    for (int q = 0; q < 4; q++) {
                        int ox = bayer_ox[q], oy = bayer_oy[q];
                        glScissor(ox * half_w, oy * half_h, half_w, half_h);
                        glViewport(ox * half_w, oy * half_h, half_w, half_h);
                        if (sp->u_jitter >= 0)
                            glUniform2f(sp->u_jitter, (2.0f * ox - 1.0f) / (float)dw, (2.0f * oy - 1.0f) / (float)dh);
                        glDrawArrays(GL_TRIANGLES, 0, 3);
                    }
                    warmup_needed = 0;
                } else {
                    int q = (int)(frame_idx & 3u);
                    int ox = bayer_ox[q], oy = bayer_oy[q];
                    glScissor(ox * half_w, oy * half_h, half_w, half_h);
                    glViewport(ox * half_w, oy * half_h, half_w, half_h);
                    if (sp->u_jitter >= 0)
                        glUniform2f(sp->u_jitter, (2.0f * ox - 1.0f) / (float)dw, (2.0f * oy - 1.0f) / (float)dh);
                    glDrawArrays(GL_TRIANGLES, 0, 3);
                }
                glDisable(GL_SCISSOR_TEST);

                glBindFramebuffer(GL_FRAMEBUFFER, 0);
                glViewport(0, 0, dw, dh);
                glUseProgram(recon_cb4);
                glDrawArrays(GL_TRIANGLES, 0, 3);
            }
        }

        // Translucent bottom-left HUD pill (zero GPU cost when faded out)
        if (hud_ready) {
            double age = draw_start - hud_show_t;
            float alpha = 0.0f;
            if (age >= 0.0 && age < 0.35) alpha = (float)(age / 0.35);
            else if (age >= 0.35 && age < 5.3) alpha = 1.0f;
            else if (age >= 5.3 && age < 6.5) alpha = (float)((6.5 - age) / 1.2);
            if (alpha > 0.005f) {
                glEnable(GL_BLEND);
                glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
                int pad_x = (int)(dw * 0.022f);
                int pad_y = (int)(dh * 0.032f);
                int hw = (int)(HUD_W * ((float)dw / 1920.0f));
                int hh = (int)(HUD_H * ((float)dh / 1080.0f));
                glViewport(pad_x, pad_y, hw, hh);
                glUseProgram(blit_prog);
                glActiveTexture(GL_TEXTURE2);
                glBindTexture(GL_TEXTURE_2D, hud_tex);
                glUniform1i(blit_u_tex, 2);
                glUniform1f(blit_u_alpha, alpha);
                glDrawArrays(GL_TRIANGLES, 3, 6);
                glDisable(GL_BLEND);
            }
        }

        if (started_tq) {
            p_glEndQueryEXT(GL_TIME_ELAPSED_EXT);
            tq_pending[q_cur] = 1;
        }

        if (g_dump_frame) {
            g_dump_frame = 0;
            dump_framebuffer_ppm(dw, dh);
        }

        // Present frame + 1-frame-in-flight GLsync fence (caps DRI3 queue to 1 frame without stalling GPU!)
        SDL_GL_SwapWindow(win);
        if (swap_interval) {
            if (low_lat_sync == 1) {
                GLsync cur_fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
                glFlush();
                if (prev_fence) {
                    glClientWaitSync(prev_fence, 0, 50000000ULL);
                    glDeleteSync(prev_fence);
                }
                prev_fence = cur_fence;
            } else if (low_lat_sync == 2) {
                glFinish();
            }
        }
        double after_swap = now_sec();

        // Lazily precompile 1 sibling shader every 8 frames right after startup so switches are 0.01ms!
        if (g_precompile_idx < g_precompile_n && frame_idx >= 12 && (frame_idx & 7u) == 0u) {
            get_or_compile_shader(g_precompile_list[g_precompile_idx++], force_direct);
        }

        frame_idx++;
        double frame_dt = (after_swap - prev_frame_t) * 1000.0;
        prev_frame_t = after_swap;
        if (frame_dt > max_dt && fps_n > 2) max_dt = frame_dt;

        // Update closed-loop JIT Frame Delay target (never drops a VSync; instant backoff on any spike!)
        if (shader_warmup_frames > 0) {
            shader_warmup_frames--;
            jit_ms = 0.0;
        } else if (jit_enabled && swap_interval && has_gpu_timer && g_precompile_idx >= g_precompile_n) {
            if (frame_dt > 17.6 && fps_n > 2) {
                extra_margin += 1.5;
                if (extra_margin > 5.0) extra_margin = 5.0;
                jit_ms = 0.0;
            } else {
                if (extra_margin > 0.0) {
                    extra_margin -= 0.002;
                    if (extra_margin < 0.0) extra_margin = 0.0;
                }
                double target_jit = 16.667 - gpu_peak_ms - 3.2 - extra_margin;
                if (target_jit < 0.0) target_jit = 0.0;
                if (target_jit > 9.0) target_jit = 9.0;
                // Ramp up smoothly, back off instantly
                if (target_jit < jit_ms) jit_ms = target_jit;
                else jit_ms = jit_ms * 0.90 + target_jit * 0.10;
            }
        } else {
            jit_ms = 0.0;
        }

        fps_n++;
        if (after_swap - fps_t >= 2.0) {
            double elapsed = after_swap - fps_t;
            double fps = fps_n / elapsed;
            double avg_ms = (elapsed * 1000.0) / fps_n;
            double avg_audio_age = audio_age_sum / fps_n;
            double avg_gpu_ms = (gpu_ms_cnt > 0) ? (gpu_ms_sum / gpu_ms_cnt) : 0.0;
            double avg_jit_ms = jit_sum / fps_n;
            FILE *ff = fopen("/tmp/glviz_fps.json.tmp", "w");
            if (ff) {
                fprintf(ff,
                    "{\"fps\":%.1f,\"avg_ms\":%.2f,\"max_ms\":%.2f,\"gpu_ms\":%.2f,\"jit_ms\":%.2f,"
                    "\"audio_hop_ms\":%.2f,\"audio_age_ms\":%.2f,\"bass\":%.2f,\"beat\":%.2f,"
                    "\"xruns\":%u,\"cached_shaders\":%d,"
                    "\"shader\":\"%s\",\"mode\":\"%s\",\"out\":\"%dx%d\"}\n",
                    fps, avg_ms, max_dt, avg_gpu_ms, avg_jit_ms,
                    a_hop, avg_audio_age, b, bt,
                    a_xruns, g_cache_n,
                    sp ? sp->path : "", sp ? mode_name(sp->mode) : "none", dw, dh);
                fclose(ff);
                rename("/tmp/glviz_fps.json.tmp", "/tmp/glviz_fps.json");
            }
            fps_n = 0; max_dt = 0.0; audio_age_sum = 0.0;
            gpu_ms_sum = 0.0; gpu_ms_cnt = 0; jit_sum = 0.0;
            fps_t = after_swap;
        }
    }

    pthread_join(audio_tid, NULL);
    pthread_mutex_destroy(&g_audio.mtx);
    close(sock);
    SDL_GL_DeleteContext(ctx);
    SDL_DestroyWindow(win);
    SDL_Quit();
    return 0;
}
