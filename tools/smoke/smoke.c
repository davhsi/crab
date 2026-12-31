// Minimal C smoke test for tinyasr: streaming session + file pass over a 16 kHz mono PCM16 WAV.
#include "tinyasr.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static float *load_wav(const char *path, size_t *n_out) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    unsigned char *buf = malloc((size_t)sz);
    fread(buf, 1, (size_t)sz, f);
    fclose(f);
    // find "data" chunk
    unsigned char *p = buf + 12;
    unsigned char *end = buf + sz;
    while (p + 8 <= end) {
        unsigned int len = (unsigned int)p[4] | ((unsigned int)p[5] << 8) | ((unsigned int)p[6] << 16) | ((unsigned int)p[7] << 24);
        if (!memcmp(p, "data", 4)) {
            p += 8;
            size_t n = len / 2;
            float *x = malloc(n * sizeof(float));
            short *s = (short *)p;
            for (size_t i = 0; i < n; i++) x[i] = s[i] / 32768.0f;
            free(buf);
            *n_out = n;
            return x;
        }
        p += 8 + len + (len & 1);
    }
    free(buf);
    return NULL;
}

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s <model.tzf> <vad.onnx> <para.tpar> <audio.wav>\n", argv[0]); return 2; }
    char err[512] = {0};
    tinyasr_models *m = tinyasr_load_file(argv[1], argv[2], err, sizeof err);
    if (!m) { fprintf(stderr, "load failed: %s\n", err); return 1; }
    tinyasr_set_threads(m, 4);
    if (!tinyasr_set_para_file(m, argv[3], err, sizeof err)) fprintf(stderr, "para failed: %s\n", err);
    printf("version=%u chunk_ms=%u langs:", tinyasr_version(), tinyasr_chunk_ms(m));
    for (uint32_t i = 0; i < tinyasr_lang_count(m); i++) printf(" %s", tinyasr_lang(m, i));
    printf("\n");

    size_t n = 0;
    float *pcm = load_wav(argv[4], &n);
    if (!pcm) { fprintf(stderr, "could not read wav %s\n", argv[4]); return 1; }
    printf("audio: %.2f s\n", n / 16000.0);

    // streaming pass, 100 ms chunks
    tinyasr_session *s = tinyasr_session_new(m, "en", NULL, 0, 0, err, sizeof err);
    if (!s) { fprintf(stderr, "session failed: %s\n", err); return 1; }
    double t0 = now_sec();
    for (size_t off = 0; off < n; off += 1600) {
        size_t c = n - off < 1600 ? n - off : 1600;
        const char *ev = tinyasr_session_push(s, pcm + off, c);
        if (ev && strcmp(ev, "[]")) printf("push @%.1fs: %s\n", off / 16000.0, ev);
    }
    const char *ev = tinyasr_session_finish(s);
    printf("finish: %s\n", ev ? ev : "(null)");
    double t1 = now_sec();
    tinyasr_session_free(s);
    printf("streaming time: %.3f s (%.1fx realtime)\n", t1 - t0, (n / 16000.0) / (t1 - t0));

    // file pass
    tinyasr_file *f = tinyasr_file_new(m, "en", 0, err, sizeof err);
    if (!f) { fprintf(stderr, "file failed: %s\n", err); return 1; }
    t0 = now_sec();
    for (size_t off = 0; off < n; off += 80000) {
        size_t c = n - off < 80000 ? n - off : 80000;
        tinyasr_file_push(f, pcm + off, c);
        for (const char *r; (r = tinyasr_file_next(f));) printf("file: %s\n", r);
    }
    tinyasr_file_finish(f);
    for (const char *r; (r = tinyasr_file_next(f));) printf("file: %s\n", r);
    t1 = now_sec();
    printf("file time: %.3f s (%.1fx realtime)\n", t1 - t0, (n / 16000.0) / (t1 - t0));
    tinyasr_file_free(f);
    tinyasr_free(m);
    free(pcm);
    return 0;
}
