#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Call only on the serial probe queue. Returned data belongs to caller.
NSDictionary<NSString *, id> * ITReadSensors(BOOL expanded);
// Explicit one-shot diagnostic; no SMC methods or writes.
NSArray<NSString *> * ITAdvancedDiagnostics(void);
NS_ASSUME_NONNULL_END
