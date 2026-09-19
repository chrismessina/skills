// Exercises the "tidtest" PAM service the way sudo would: as root, for a named
// user. Prints the PAM result so the module can be validated before sudo_local
// is touched.
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>

static int conv_fn(int n, const struct pam_message **msg, struct pam_response **resp, void *data) {
  (void)msg; (void)data;
  *resp = calloc((size_t)n, sizeof(struct pam_response));
  return *resp ? PAM_SUCCESS : PAM_BUF_ERR;
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: pamtest <user>\n"); return 64; }
  struct pam_conv conv = { conv_fn, NULL };
  pam_handle_t *pamh = NULL;
  int rc = pam_start("tidtest", argv[1], &conv, &pamh);
  if (rc != PAM_SUCCESS) { fprintf(stderr, "pam_start: %d\n", rc); return 1; }
  rc = pam_authenticate(pamh, 0);
  printf("pam_authenticate = %d (%s)\n", rc, pam_strerror(pamh, rc));
  pam_end(pamh, rc);
  return rc == PAM_SUCCESS ? 0 : 2;
}
