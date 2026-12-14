#ifndef TAGKITC_H
#define TAGKITC_H
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TKFile TKFile;

// Open / close. Returns NULL on failure.
TKFile *tk_open(const char *path);
void    tk_close(TKFile *f);
long long tk_duration_ms(TKFile *f); // -1 when the file has no audio properties

// Generic key/value access over TagLib's unified property map.
// Caller frees returned strings with tk_free_string / arrays with tk_free_strings.
char  **tk_property(TKFile *f, const char *key, size_t *out_count); // multi-value
// False when the format can't store `key` (the value is then not set).
bool    tk_set_property(TKFile *f, const char *key, const char *const *values, size_t count);
char  **tk_all_keys(TKFile *f, size_t *out_count);

// Cover art (first picture). Data is heap-allocated; free with tk_free_bytes.
unsigned char *tk_cover(TKFile *f, size_t *out_len, char **out_mime);
bool           tk_set_cover(TKFile *f, const unsigned char *data, size_t len, const char *mime);
bool           tk_remove_cover(TKFile *f);

// Persist changes to disk. Returns false on failure. id3v2_version: 3 or 4 to write that
// ID3v2 version, 0 to keep the file's own. remove_id3v1: drop an MP3's ID3v1 tag; otherwise
// an existing one is kept and updated, and none is added.
bool tk_save(TKFile *f, int id3v2_version, bool remove_id3v1);

void tk_free_string(char *s);
void tk_free_strings(char **a, size_t count);
void tk_free_bytes(unsigned char *b);

#ifdef __cplusplus
}
#endif
#endif
