#ifndef LETSASSIST_USER_VAULT_H
#define LETSASSIST_USER_VAULT_H
#include <stdint.h>
/* NULL directory means the current user's LetsAssist settings directory.
   0=success, 1=missing, negative=error; never fall back after an error.
   Write replace=0 is insert-if-absent; read back to resolve concurrent migration.
   Zero-length records are tombstones and must not trigger legacy migration. */
int la_user_vault_read(const char *directory,const char *name,void *out,
                       uint32_t capacity,uint32_t *length);
int la_user_vault_write(const char *directory,const char *name,const void *data,
                        uint32_t length,int replace);
int la_user_secret_transform(const char *directory,int encrypt,const void *input,
                             uint32_t length,void *output,uint32_t capacity,
                             uint32_t *actual);
#endif
