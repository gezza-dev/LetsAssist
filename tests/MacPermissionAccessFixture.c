/* Permission routing fixture only. Never invokes TCC or System Settings. */
static int trusted, screen, disk, open_ok;
static int input_checks, input_requests, screen_requests, opens, last_pane;
void la_test_reset(int input, int capture, int full_disk, int url_ok) {
    trusted=input; screen=capture; disk=full_disk; open_ok=url_ok;
    input_checks=input_requests=screen_requests=opens=0; last_pane=-1;
}
int la_test_counter(int field) {
    switch(field) {
        case 0:return input_checks; case 1:return input_requests;
        case 2:return screen_requests; case 3:return opens;
        case 4:return last_pane; default:return -1;
    }
}
int la_input_permission(int request) {
    if(request) input_requests++; else input_checks++;
    return trusted;
}
int la_capture_permission(int request) {
    if(request) screen_requests++;
    return screen;
}
int la_full_disk_permission(void) { return disk; }
int la_open_permission_settings(int permission) {
    opens++; last_pane=permission; return open_ok;
}
