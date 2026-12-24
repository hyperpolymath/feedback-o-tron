/* SPDX-License-Identifier: MPL-2.0
 * Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
 *
 * Calls every function of the shared library from C, through its header.
 */
#include <stdio.h>
#include <string.h>

#include "feedback_o_tron.h"

static int failures = 0;

static void check(int ok, const char *what) {
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", what);
        failures++;
    }
}

static uint32_t https(const char *url) {
    return feedback_o_tron_validate_https((const uint8_t *)url, strlen(url));
}

int main(void) {
    check(strcmp(feedback_o_tron_version(), "1.0.0") == 0, "version");

    /* elixir-mcp/test/deduplicator_test.exs expects the same value for the
     * title "Crash on save" and the body "It crashes". */
    const char *text = "crash on save:it crashes";
    char *hash = feedback_o_tron_compute_hash((const uint8_t *)text, strlen(text));
    check(hash && strcmp(hash, "3ed70d0c13068d97") == 0, "hash matches the engine's");
    feedback_o_tron_free_string(hash);

    char *empty = feedback_o_tron_compute_hash((const uint8_t *)"", 0);
    check(empty && strcmp(empty, "e3b0c44298fc1c14") == 0, "hash of nothing");
    feedback_o_tron_free_string(empty);
    check(feedback_o_tron_compute_hash(NULL, 0) == NULL, "hash of NULL");

    char *one = feedback_o_tron_generate_id();
    char *two = feedback_o_tron_generate_id();
    check(one && two && strlen(one) == 11 && strlen(two) == 11, "id length");
    check(one && two && strcmp(one, two) != 0, "ids differ");
    check(one && strspn(one, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
                             "0123456789-_") == 11, "id is URL-safe");
    feedback_o_tron_free_string(one);
    feedback_o_tron_free_string(two);

    check(https("https://github.com/o/r") == 1, "https accepted");
    check(https("http://github.com/o/r") == 0, "http refused");
    check(https("https://") == 0, "scheme alone refused");
    check(https("") == 0, "empty refused");
    check(feedback_o_tron_validate_https(NULL, 0) == 0, "NULL refused");

    feedback_o_tron_free_string(NULL);

    if (failures == 0) puts("ok: every function called from C");
    return failures != 0;
}
