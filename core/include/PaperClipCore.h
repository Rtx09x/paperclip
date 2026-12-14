#pragma once
// Supply UTF-8 JSON. Calls are synchronous. Release each result once.
char *paperclip_request(const char *request);
void paperclip_free(char *result);
