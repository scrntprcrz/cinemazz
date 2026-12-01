#ifndef CINE_TORRENT_H
#define CINE_TORRENT_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CTSession CTSession;

typedef struct {
    int64_t contiguous;
    int64_t verified;
    int64_t peerBytes;
    int32_t peers;
    int32_t rate;
    int32_t failed;
} CTStatus;

CTSession *ct_open(const char *magnet, const char *directory, const void *metadata, int32_t size);
bool ct_offer_metadata(CTSession *session, const void *metadata, int32_t size);
int32_t ct_export_metadata(CTSession *session, void *output, int32_t capacity);
void ct_close(CTSession *session);
int32_t ct_file_count(CTSession *session);
int64_t ct_file_size(CTSession *session, int32_t file);
int64_t ct_file_offset(CTSession *session, int32_t file);
bool ct_file_is_padding(CTSession *session, int32_t file);
bool ct_file_path(CTSession *session, int32_t file, char *output, int32_t capacity);
int32_t ct_piece_length(CTSession *session);
int32_t ct_piece_size(CTSession *session, int32_t piece);
bool ct_select(CTSession *session, int32_t file);
void ct_prioritize(CTSession *session, int64_t offset, int64_t length);
CTStatus ct_status(CTSession *session);
int32_t ct_error_message(CTSession *session, char *output, int32_t capacity);
int32_t ct_read(CTSession *session, int64_t offset, void *output, int32_t capacity);
bool ct_supply_piece(CTSession *session, int32_t piece, const void *data, int32_t size);

#ifdef __cplusplus
}
#endif

#endif
