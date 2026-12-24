/* SPDX-License-Identifier: MPL-2.0
 * Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
 *
 * C interface to libfeedback_o_tron. src/main.zig documents each function.
 * test/call_from_c.c is compiled against this header, so it cannot drift.
 */
#ifndef FEEDBACK_O_TRON_H
#define FEEDBACK_O_TRON_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Static storage: do not free. */
const char *feedback_o_tron_version(void);

/* These two return a string to pass to feedback_o_tron_free_string, or NULL. */
char *feedback_o_tron_compute_hash(const uint8_t *input, size_t len);
char *feedback_o_tron_generate_id(void);

uint32_t feedback_o_tron_validate_https(const uint8_t *url, size_t len);
void feedback_o_tron_free_string(char *string);

#ifdef __cplusplus
}
#endif
#endif
