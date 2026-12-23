#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <bzlib.h>
#include "Pair.h"
typedef struct RRDevice RRDevice;
#include "Reach.h"
#include "Image.h"
#include "Context.h"
void rr_device_close(RRDevice *);
void rr_device_bare_inputs(RRDevice *, bool);
void rr_device_stop_at(RRDevice *, const uint8_t *);
void rr_flag_raise(uint8_t *);
void rr_flag_lower(uint8_t *);
char *rr_device_button(RRDevice *, const char *);
// Engine/device/src/moves.rs
char *bail_chord(RRDevice *, const char *, uint32_t times);
char *bail_glide(RRDevice *, double, double, double, double, uint32_t);
char *bail_copied(RRDevice *, bool all, uint32_t most);
uint8_t rr_device_way(RRDevice *);
char *rr_device_screen(RRDevice *);
char *rr_device_tap(RRDevice *, double, double);
char *rr_device_swipe(RRDevice *, double, double, double, double, uint32_t);
char *rr_device_type(RRDevice *, const char *);
char *rr_device_paste(RRDevice *, const char *);
char *rr_device_activate(RRDevice *, const char *);
uint8_t *rr_device_screenshot(RRDevice *, size_t *, char **);
void rr_string_free(char *);
void rr_bytes_free(uint8_t *, size_t);
// Engine/device/src/loopback.rs
int32_t bail_loopback_start(void);
void bail_loopback_stop(void);
uint64_t bail_loopback_returned(void);
