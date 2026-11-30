#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// `log` does nothing unless the Debug switch is on (Settings -> SpringArtworkReborn -> Troubleshooting). It is a macro, so
// the arguments are not evaluated while Debug is off. While on, each line goes to the unified log with the
// "SpringArtworkReborn:" prefix and is appended to a log file (capped at SALogFileMaxBytes, rotated to <name>.1).
// The tweak runs in SpringBoard and in Spotify; SpringBoard owns the preference and shares it with Spotify
// through a notify state, as Spotify's sandbox cannot read the preference file.

#define SALogFileMaxBytes (128 * 1024)

#undef log
#define log(fmt, ...) do { if (SADebugOn) SALogWrite(@"" fmt, ##__VA_ARGS__); } while (0)

extern BOOL SADebugOn;

void SALogWrite(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// Used by the preference bundle: the SpringBoard log, newest last, limited to the last maxBytes characters.
NSString *SALogFileRead(NSUInteger maxBytes);
void SALogFileClear(void);

#ifdef __cplusplus
}
#endif
