// PaperClip's stream helper should live exactly as long as the app that launched it.
#import <dispatch/dispatch.h>
#import <stdlib.h>
#import <unistd.h>

static dispatch_source_t parentExit;

__attribute__((constructor)) static void observePaperClipExit(void) {
    const char *owner = getenv("PAPERCLIP_STREAM_OWNER");
    if (!owner) return;
    pid_t parent = getppid();
    if (parent <= 1 || parent != atoi(owner)) _exit(0);

    parentExit = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, parent, DISPATCH_PROC_EXIT,
                                        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (!parentExit) return;
    dispatch_source_set_event_handler(parentExit, ^{ _exit(0); });
    dispatch_activate(parentExit);
    // Cover a parent exit between obtaining the PID and registering the source.
    if (getppid() != parent) _exit(0);
}
