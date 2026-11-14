#include <libei.h>
#include <linux/input-event-codes.h>
typedef struct {
    uint32_t kind,action,button,x,y,page,usage,codepoint;
    int32_t wheel;
} LinuxInputEvent;
typedef struct {struct ei_device *device;int resumed,emulating;} LinuxEIDevice;
typedef struct {
    struct ei *ei;
    LinuxEIDevice devices[16];
    int mode; /* 1 libei, 2 legacy portal, 0 unavailable */
    int wanted,enabled;
    uint32_t capabilities,sequence;
    uint64_t generation,applied;
    uint32_t text_keysym; /* Release remains pending until the portal acknowledges it. */
    LinuxInputEvent events[128];
    unsigned count;
    uint8_t keys[KEY_CNT],buttons[5];
    char *mapping;
    int banner_valid,pointer_known,main_window_control,notify_relative;
    int pointer_prediction;double predicted_x,predicted_y;gint64 pointer_sent_at;
    int32_t banner_left,banner_top;
    uint32_t banner_width,banner_height,pointer_x,pointer_y;
    uint8_t logical_buttons[5]; /* 0 up, 1 forwarded down, 2 suppressed down */
    pthread_cond_t condition;
} LinuxInputState;
