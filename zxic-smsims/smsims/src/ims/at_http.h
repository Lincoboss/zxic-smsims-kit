#ifndef AT_HTTP_H
#define AT_HTTP_H

#define AT_HTTP_HAS_FAILED 1

#include <stddef.h>

#define AT_HTTP_TIMEOUT_MS 30000

enum at_transport { AT_TRANSPORT_INTERNAL = 1, AT_TRANSPORT_WEB = 2 };

struct at_http {
    const char *address;
    const char *interface;
    char cookie[256];
    int ipc_ready;
    int http_ready;
    int last_ipc;
    int failed;
};

/* The password is only used to log in; the caller owns its storage. */
int at_http_login(struct at_http *client, const char *password);

/* Try the device AT service first, then the authenticated web interface. */
int at_http_command(struct at_http *client, const char *command,
                    char *result, size_t result_size);

/* Do not replay a command after an ambiguous transport failure. */
int at_http_command_once(struct at_http *client, const char *command,
                         char *result, size_t result_size);

int at_http_command_web(struct at_http *client, const char *command,
                        char *result, size_t result_size);
int at_http_command_alternate(struct at_http *client, const char *command,
                              char *result, size_t result_size);

/* Send once on the selected AT interface. */
int at_http_command_on(struct at_http *client, enum at_transport transport,
                       const char *command, char *result, size_t result_size);

/* Same as above with an explicit wait for the reply. */
int at_http_command_on_timeout(struct at_http *client, enum at_transport transport,
                               const char *command, char *result, size_t result_size,
                               int timeout_ms);

#endif
