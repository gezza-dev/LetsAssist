/* Demand-only Secret Service adapter. Loading this library never opens a
   collection, reads credentials, or requests a keyring unlock. */
#include <libsecret/secret.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>

static const SecretSchema schema = {
    "org.letsassist.LetsAssist.credentials", SECRET_SCHEMA_NONE,
    {{"account", SECRET_SCHEMA_ATTRIBUTE_STRING}, {NULL, 0}},
    0, NULL, NULL, NULL, NULL, NULL, NULL, NULL
};

static int valid_account(const char *account) {
    if (!account || !*account || strlen(account)>128) return 0;
    for (const unsigned char *p=(const unsigned char *)account;*p;p++)
        if (!g_ascii_isalnum(*p) && *p!='-' && *p!='_' && *p!='.') return 0;
    return 1;
}

int la_settings_abi(void) { return 1; }

int la_settings_read(const char *account,void *out,uint32_t capacity,uint32_t *length) {
    GError *error=NULL;
    if (!length) return EINVAL;
    *length=0;
    if (!valid_account(account) || !out || !capacity || capacity>16384) return EINVAL;
    /* The convenience lookup API can unlock collections. Background loads
       must instead distinguish a locked archive from an absent credential. */
    GHashTable *attributes=secret_attributes_build(&schema,"account",account,NULL);
    GList *items=secret_service_search_sync(NULL,&schema,attributes,SECRET_SEARCH_ALL,NULL,&error);
    g_hash_table_unref(attributes);
    if (error) { g_error_free(error); if(items)g_list_free_full(items,g_object_unref);return EIO; }
    if (!items) return 1;
    int status=0;
    if (items->next) status=EEXIST;
    else if (secret_item_get_locked(SECRET_ITEM(items->data))) status=EACCES;
    else if (!secret_item_load_secret_sync(SECRET_ITEM(items->data),NULL,&error)) status=EIO;
    else {
        SecretValue *value=secret_item_get_secret(SECRET_ITEM(items->data));
        if (!value) status=EACCES;
        else {
            gsize size=0;const char *secret=secret_value_get(value,&size);
            if (size>capacity) status=EOVERFLOW;
            else if (!secret || memchr(secret,0,size)) status=EINVAL;
            else { memcpy(out,secret,size); *length=(uint32_t)size; }
            secret_value_unref(value);
        }
    }
    if(error)g_error_free(error);
    g_list_free_full(items,g_object_unref);
    return status;
}

int la_settings_write(const char *account,const void *bytes,uint32_t length) {
    if (!valid_account(account) || !bytes || !length || length>16384 ||
        memchr(bytes,0,length) || !g_utf8_validate(bytes,length,NULL)) return EINVAL;
    char *text=g_strndup(bytes,length); GError *error=NULL;
    gboolean ok=secret_password_store_sync(&schema,SECRET_COLLECTION_DEFAULT,
        "LetsAssist Internet credentials",text,NULL,&error,"account",account,NULL);
    explicit_bzero(text,length); g_free(text);
    if (error) { g_error_free(error); return EIO; }
    return ok?0:EIO;
}

int la_settings_delete(const char *account) {
    if (!valid_account(account)) return EINVAL;
    GError *error=NULL;
    secret_password_clear_sync(&schema,NULL,&error,"account",account,NULL);
    if (error) { g_error_free(error); return EIO; }
    return 0;
}
