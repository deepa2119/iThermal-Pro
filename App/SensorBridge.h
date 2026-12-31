#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Call only on the serial probe queue. Returned data belongs to caller.
NSDictionary<NSString *, id> * ITReadSensors(BOOL expanded);
NS_ASSUME_NONNULL_END
