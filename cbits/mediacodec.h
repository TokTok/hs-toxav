#ifndef HS_TOXAV_CBITS_MEDIACODEC_H
#define HS_TOXAV_CBITS_MEDIACODEC_H

#include <stdint.h>

typedef struct Hstoxav_MediaCodec Hstoxav_MediaCodec;

/*
 * Create an Android MediaCodec encoder for a MIME type accepting I420 frames with millisecond
 * timestamps. Returns NULL and writes the error to `why` if no compatible encoder exists. Android
 * versions before 9 are unsupported because input buffer layouts are not exposed.
 */
Hstoxav_MediaCodec *hstoxav_mediacodec_encoder_new(const char *mime, int width, int height, int bit_rate,
                                                   int gop, char *why, int why_size);
void hstoxav_mediacodec_free(Hstoxav_MediaCodec *codec);

/* Write the encoder name and required input frame layout to text. */
void hstoxav_mediacodec_describe(const Hstoxav_MediaCodec *codec, char *text, int size);

/* Write the last failure message to text. */
void hstoxav_mediacodec_error(const Hstoxav_MediaCodec *codec, char *text, int size);

/* Set the bit rate. Returns 0 once the encoder sends at the new rate, negative on error. */
int hstoxav_mediacodec_set_bit_rate(Hstoxav_MediaCodec *codec, int bit_rate);

/* Send a frame. Returns 0 once the frame waits to be encoded, 1 when the encoder is busy and
 * skips it, negative on error. */
int hstoxav_mediacodec_send_frame(Hstoxav_MediaCodec *codec, const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                  int64_t pts, int key);
/* Receive an encoded frame. Returns 0 with a frame that stays valid until the next call, 1 for
 * none ready, negative on error. Key frames start with the stream's parameter sets. */
int hstoxav_mediacodec_receive_packet(Hstoxav_MediaCodec *codec, const uint8_t **data, int *size, int *key,
                                      int64_t *pts);

#endif /* HS_TOXAV_CBITS_MEDIACODEC_H */
