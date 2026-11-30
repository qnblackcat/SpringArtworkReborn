#import "SALog.h"
#import "SettingsKeys.h"
#import <notify.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

BOOL SADebugOn = NO;

#define kDebugStateNotification "com.qn.springartworkreborn/debugState"
#define kSpringBoardBundleIDString @"com.apple.springboard"
#define kSpotifyBundleIDPrefix @"com.spotify.client"

static NSString *const SARecordSeparator = @"\x1e";

// The first directory the process may really write to wins; the reader looks at the SpringBoard one.
static NSArray<NSString *> *SALogDirectories(void) {
	return @[
		@"/var/mobile/Library/Caches/SpringArtworkReborn",
		[NSTemporaryDirectory() stringByAppendingPathComponent:@"SpringArtworkReborn"],
	];
}

static NSString *SAWritableDirectory(void) {
	static NSString *directory;
	static BOOL failed;
	if (directory || failed) return directory;
	for (NSString *candidate in SALogDirectories()) {
		if (![[NSFileManager defaultManager] createDirectoryAtPath:candidate withIntermediateDirectories:YES attributes:nil error:NULL]) continue;
		// access() can say yes where the sandbox still refuses open(): try a real file
		NSString *probe = [candidate stringByAppendingPathComponent:@".probe"];
		int fd = open(probe.fileSystemRepresentation, O_WRONLY | O_CREAT, 0644);
		if (fd < 0) continue;
		close(fd);
		unlink(probe.fileSystemRepresentation);
		directory = candidate;
		return directory;
	}
	failed = YES;
	NSLog(@"SpringArtworkReborn: no writable log directory, debug log file disabled");
	return nil;
}

static void SALogFileAppend(NSString *text) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		queue = dispatch_queue_create("com.qn.springartworkreborn.log", DISPATCH_QUEUE_SERIAL);
	});
	long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000);
	NSString *process = [[NSProcessInfo processInfo] processName];
	NSString *record = [NSString stringWithFormat:@"%@%lld %@ %@\n", SARecordSeparator, millis, process, text];
	dispatch_async(queue, ^{
		NSString *directory = SAWritableDirectory();
		if (!directory) return;
		NSString *path = [directory stringByAppendingPathComponent:[process stringByAppendingString:@".log"]];
		struct stat st;
		if (stat(path.fileSystemRepresentation, &st) == 0 && st.st_size >= SALogFileMaxBytes) {
			rename(path.fileSystemRepresentation, [path stringByAppendingString:@".1"].fileSystemRepresentation);
		}
		int fd = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
		if (fd < 0) return;
		const char *bytes = record.UTF8String;
		write(fd, bytes, strlen(bytes));
		close(fd);
	});
}

void SALogWrite(NSString *format, ...) {
	va_list args;
	va_start(args, format);
	NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	NSLog(@"SpringArtworkReborn: %@", text);
	SALogFileAppend(text);
}

NSString *SALogFileRead(NSUInteger maxBytes) {
	NSString *directory = SALogDirectories().firstObject;
	NSMutableString *result = [NSMutableString new];
	for (NSString *name in @[@"SpringBoard.log.1", @"SpringBoard.log"]) {
		NSString *content = [NSString stringWithContentsOfFile:[directory stringByAppendingPathComponent:name]
		                                              encoding:NSUTF8StringEncoding
		                                                 error:NULL];
		if (!content) continue;
		for (NSString *record in [content componentsSeparatedByString:SARecordSeparator]) {
			NSRange space = [record rangeOfString:@" "];
			if (!record.length || space.location == NSNotFound) continue;
			double millis = [[record substringToIndex:space.location] doubleValue];
			NSDateFormatter *formatter = [NSDateFormatter new];
			formatter.dateFormat = @"HH:mm:ss.SSS";
			NSString *time = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:millis / 1000.0]];
			[result appendFormat:@"%@ %@", time, [record substringFromIndex:space.location + 1]];
		}
	}
	if (result.length > maxBytes)
		return [result substringFromIndex:result.length - maxBytes];
	return result;
}

void SALogFileClear(void) {
	for (NSString *directory in SALogDirectories())
		[[NSFileManager defaultManager] removeItemAtPath:directory error:NULL];
}

static int debugStateToken;

static void SAReloadDebugSetting(void) {
	if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:kSpringBoardBundleIDString]) {
		NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
		BOOL on = [preferences[kDebug] boolValue];
		if (on != SADebugOn) {
			SADebugOn = on;
			notify_set_state(debugStateToken, on);
			notify_post(kDebugStateNotification);
		}
	} else {
		uint64_t state = 0;
		notify_get_state(debugStateToken, &state);
		SADebugOn = state != 0;
	}
}

__attribute__((constructor)) static void SALogInit(void) {
	NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
	BOOL springBoard = [bundleID isEqualToString:kSpringBoardBundleIDString];
	if (!springBoard && ![bundleID hasPrefix:kSpotifyBundleIDPrefix])
		return;

	notify_register_check(kDebugStateNotification, &debugStateToken);
	int token;
	if (springBoard) {
		notify_register_dispatch(kSettingsChanged, &token, dispatch_get_main_queue(), ^(int _) {
			SAReloadDebugSetting();
		});
		// The state is not set yet on boot, so make sure it gets published even when the switch is off
		SADebugOn = NO;
		NSDictionary *preferences = [NSDictionary dictionaryWithContentsOfFile:kPrefPath];
		SADebugOn = [preferences[kDebug] boolValue];
		notify_set_state(debugStateToken, SADebugOn);
	} else {
		notify_register_dispatch(kDebugStateNotification, &token, dispatch_get_main_queue(), ^(int _) {
			SAReloadDebugSetting();
		});
		SAReloadDebugSetting();
	}
}
