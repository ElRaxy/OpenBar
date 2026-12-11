// muster-voz: el motor de dictado local del notch, un proceso que vive mientras se dicta.
// Carga una vez un modelo GGUF de transcribe.cpp (el motor de Handy, MIT) y transcribe WAV de 16 kHz mono.
//
//   muster-voz MODELO.gguf [idioma]
//
// Protocolo, una línea JSON por evento en stdout:
//   al cargar:            {"listo":true,"carga_ms":812}       o  {"error":"..."} y sale con 1
//   por cada línea de stdin con la ruta de un WAV:
//                         {"texto":"...","ms":143}            o  {"error":"..."}
// Fin de stdin (la app se cerró, se cayó o lo paró): libera el modelo y sale con 0. Y si el padre muere mientras
// otro proceso aún tiene el otro extremo de stdin, un hilo lo ve (getppid cambia) y sale. Así no queda huérfano.
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "transcribe.h"

static double ms_desde(struct timespec a) {
    struct timespec b;
    clock_gettime(CLOCK_MONOTONIC, &b);
    return (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6;
}

static void json_texto(const char *s) {
    putchar('"');
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        if (*p == '"' || *p == '\\') { putchar('\\'); putchar(*p); }
        else if (*p == '\n') fputs("\\n", stdout);
        else if (*p < 0x20) printf("\\u%04x", *p);
        else putchar(*p);
    }
    putchar('"');
}

static void error(const char *motivo) {
    fputs("{\"error\":", stdout);
    json_texto(motivo);
    fputs("}\n", stdout);
    fflush(stdout);
}

static uint32_t le32(const unsigned char *b) { return b[0] | b[1] << 8 | b[2] << 16 | (uint32_t)b[3] << 24; }
static uint16_t le16(const unsigned char *b) { return b[0] | b[1] << 8; }

// WAV de 16 kHz mono, PCM de 16 bits o float de 32. Devuelve las muestras en [-1, 1] o NULL con el motivo.
static float *leer_wav(const char *ruta, int *n, const char **motivo) {
    FILE *f = fopen(ruta, "rb");
    if (!f) { *motivo = "no se puede abrir el wav"; return NULL; }
    unsigned char cab[12], trozo[8];
    int formato = 0, canales = 0, bits = 0;
    uint32_t hz = 0;
    float *pcm = NULL;
    *motivo = "wav sin datos";
    if (fread(cab, 1, 12, f) != 12 || memcmp(cab, "RIFF", 4) || memcmp(cab + 8, "WAVE", 4)) {
        *motivo = "no es un wav"; goto fin;
    }
    while (fread(trozo, 1, 8, f) == 8) {
        uint32_t largo = le32(trozo + 4);
        if (!memcmp(trozo, "fmt ", 4)) {
            unsigned char fm[40] = {0};
            uint32_t leer = largo < sizeof fm ? largo : sizeof fm;
            if (fread(fm, 1, leer, f) != leer) { *motivo = "fmt corto"; goto fin; }
            if (largo > leer) fseek(f, largo - leer, SEEK_CUR);
            formato = le16(fm); canales = le16(fm + 2); hz = le32(fm + 4); bits = le16(fm + 14);
            if (formato == 0xFFFE && largo >= 26) formato = le16(fm + 24);   // WAVE_FORMAT_EXTENSIBLE
        } else if (!memcmp(trozo, "data", 4)) {
            if (hz != 16000 || canales != 1) { *motivo = "el wav tiene que ser 16 kHz mono"; goto fin; }
            int ancho = bits / 8;
            if (!((formato == 1 && bits == 16) || (formato == 3 && bits == 32))) {
                *motivo = "el wav tiene que ser pcm de 16 bits o float de 32"; goto fin;
            }
            *n = (int)(largo / ancho);
            if (*n <= 0) goto fin;
            unsigned char *crudo = malloc(largo);
            pcm = malloc(sizeof(float) * *n);
            if (!crudo || !pcm || fread(crudo, 1, largo, f) != largo) {
                free(crudo); free(pcm); pcm = NULL; *motivo = "wav cortado"; goto fin;
            }
            for (int i = 0; i < *n; i++) {
                if (formato == 1) pcm[i] = (int16_t)le16(crudo + 2 * i) / 32768.0f;
                else { float v; memcpy(&v, crudo + 4 * i, 4); pcm[i] = v == v ? v : 0; }
            }
            free(crudo);
            goto fin;
        } else {
            fseek(f, largo + (largo & 1), SEEK_CUR);
        }
    }
fin:
    fclose(f);
    return pcm;
}

static pid_t padre;

static void *vigilar_padre(void *nada) {
    (void)nada;
    while (getppid() == padre) sleep(1);
    _exit(0);
}

int main(int argc, char **argv) {
    padre = getppid();
    pthread_t hilo;
    if (pthread_create(&hilo, NULL, vigilar_padre, NULL) == 0) pthread_detach(hilo);
    if (argc < 2) { error("uso: muster-voz MODELO.gguf [idioma]"); return 2; }
    const char *idioma = argc > 2 ? argv[2] : NULL;
    transcribe_log_set(NULL, NULL);
    struct timespec t0;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    if (transcribe_init_backends_default() != TRANSCRIBE_OK) { error("sin backend de cálculo"); return 1; }
    struct transcribe_session *s = NULL;
    transcribe_status st = transcribe_open(argv[1], NULL, NULL, &s);
    if (st != TRANSCRIBE_OK) { error(transcribe_status_string(st)); return 1; }

    // El idioma solo se pasa si el modelo lo declara; si no, el modelo detecta.
    struct transcribe_capabilities cap;
    transcribe_capabilities_init(&cap);
    const char *pista = NULL;
    if (idioma && transcribe_model_get_capabilities(transcribe_get_model(s), &cap) == TRANSCRIBE_OK)
        for (int i = 0; i < cap.n_languages; i++)
            if (!strcmp(cap.languages[i], idioma)) pista = idioma;

    printf("{\"listo\":true,\"carga_ms\":%.0f,\"backend\":", ms_desde(t0));
    json_texto(transcribe_model_backend(transcribe_get_model(s)));
    printf(",\"idioma\":");
    json_texto(pista ? pista : "auto");
    puts("}");
    fflush(stdout);

    char ruta[4096];
    while (fgets(ruta, sizeof ruta, stdin)) {
        ruta[strcspn(ruta, "\r\n")] = 0;
        if (!ruta[0]) continue;
        struct timespec t;
        clock_gettime(CLOCK_MONOTONIC, &t);
        int n = 0;
        const char *motivo = NULL;
        float *pcm = leer_wav(ruta, &n, &motivo);
        if (!pcm) { error(motivo); continue; }
        struct transcribe_run_params rp;
        transcribe_run_params_init(&rp);
        rp.language = pista;
        st = transcribe_run(s, pcm, n, &rp);
        free(pcm);
        if (st != TRANSCRIBE_OK && st != TRANSCRIBE_ERR_OUTPUT_TRUNCATED && st != TRANSCRIBE_ERR_OUTPUT_REPETITION) {
            error(transcribe_status_string(st));
            continue;
        }
        const char *texto = transcribe_full_text(s);
        fputs("{\"texto\":", stdout);
        json_texto(texto ? texto : "");
        printf(",\"ms\":%.0f}\n", ms_desde(t));
        fflush(stdout);
    }
    transcribe_session_free(s);
    return 0;
}
