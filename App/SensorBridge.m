#import "SensorBridge.h"
#import <CoreFoundation/CoreFoundation.h>
#import <TargetConditionals.h>
#import <dlfcn.h>
#import <math.h>
#import <stdint.h>

#if !TARGET_OS_SIMULATOR
typedef CFTypeRef (*CreateClient)(CFAllocatorRef);
typedef void (*SetMatching)(CFTypeRef, CFDictionaryRef);
typedef CFArrayRef (*CopyServices)(CFTypeRef);
typedef CFTypeRef (*CopyProperty)(CFTypeRef, CFStringRef);
typedef CFTypeRef (*CopyEvent)(CFTypeRef, int64_t, int32_t, int64_t);
typedef double (*GetFloat)(CFTypeRef, uint32_t);
typedef uint32_t (*GetEventType)(CFTypeRef);
typedef CFMutableDictionaryRef (*ServiceMatching)(const char *);
typedef uint32_t (*GetMatchingService)(uint32_t, CFDictionaryRef);
typedef CFTypeRef (*RegistryProperty)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t);
typedef int (*ReleaseObject)(uint32_t);

static NSString *keyString(id property) {
    if (![property isKindOfClass:NSNumber.class]) return @"";
    uint32_t key = [property unsignedIntValue];
    if (!key) return @"";
    char chars[5] = { (char)(key >> 24), (char)(key >> 16), (char)(key >> 8), (char)key, 0 };
    for (int i = 0; i < 4; i++) if (chars[i] < 32 || chars[i] > 126)
        return [NSString stringWithFormat:@"0x%08X", key];
    return [NSString stringWithUTF8String:chars] ?: @"";
}
#endif

NSDictionary<NSString *, id> *ITReadSensors(BOOL expanded) {
#if TARGET_OS_SIMULATOR
    return @{@"rows": @[], @"status": @"Simulator: hardware readings unavailable", @"registryStatus": @"Not attempted", @"discovery": @"Unavailable"};
#else
    // Framework lifetime is process-wide; client is created once, exclusively used by serial queue.
    static void *handle = NULL;
    static CFTypeRef client = NULL;
    static BOOL lastExpanded = NO;
    static BOOL configured = NO;
    if (!handle) handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    if (!handle) return @{@"rows": @[], @"status": @"IOKit could not be loaded", @"registryStatus": @"Not attempted", @"discovery": @"Unavailable"};

    CreateClient create = (CreateClient)dlsym(handle, "IOHIDEventSystemClientCreate");
    SetMatching match = (SetMatching)dlsym(handle, "IOHIDEventSystemClientSetMatching");
    CopyServices services = (CopyServices)dlsym(handle, "IOHIDEventSystemClientCopyServices");
    CopyProperty prop = (CopyProperty)dlsym(handle, "IOHIDServiceClientCopyProperty");
    CopyEvent event = (CopyEvent)dlsym(handle, "IOHIDServiceClientCopyEvent");
    GetFloat value = (GetFloat)dlsym(handle, "IOHIDEventGetFloatValue");
    GetEventType eventType = (GetEventType)dlsym(handle, "IOHIDEventGetType");
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray *inventory = [NSMutableArray array];
    NSUInteger extra = 0;
    NSString *status = @"HID symbols unavailable";
    if (create && match && services && prop && event && value) {
        if (!client) client = create(kCFAllocatorDefault);
        if (client && (!configured || lastExpanded != expanded)) {
            NSDictionary *filter = @{@"PrimaryUsagePage": @0xff00, @"PrimaryUsage": @5};
            match(client, expanded ? NULL : (__bridge CFDictionaryRef)filter);
            lastExpanded = expanded;
            configured = YES;
        }
        status = @"HID client unavailable";
        if (client) {
            CFArrayRef found = services(client);
            status = @"HID service list unavailable";
            if (found) {
                CFIndex count = CFArrayGetCount(found);
                status = [NSString stringWithFormat:@"%ld %@ HID services", (long)count, expanded ? @"visible" : @"matching temperature"];
                for (CFIndex i = 0; i < MIN(count, 512); i++) {
                    @autoreleasepool {
                        CFTypeRef service = CFArrayGetValueAtIndex(found, i);
                        if (!service) continue;
                        id nameObj = CFBridgingRelease(prop(service, CFSTR("Product")));
                        NSString *name = [nameObj isKindOfClass:NSString.class] ? nameObj : @"Unnamed temperature service";
                        NSString *key = keyString(CFBridgingRelease(prop(service, CFSTR("LocationID"))));
                        id pageObj = CFBridgingRelease(prop(service, CFSTR("PrimaryUsagePage")));
                        id usageObj = CFBridgingRelease(prop(service, CFSTR("PrimaryUsage")));
                        unsigned int page = [pageObj isKindOfClass:NSNumber.class] ? [pageObj unsignedIntValue] : 0;
                        unsigned int usage = [usageObj isKindOfClass:NSNumber.class] ? [usageObj unsignedIntValue] : 0;
                        // The matching query is itself evidence for the known page in standard mode.
                        BOOL standard = !expanded || (page == 0xff00 && usage == 5);
                        NSString *lower = name.lowercaseString;
                        BOOL label = [lower containsString:@"temperature"] || [lower containsString:@"temp"] ||
                                     [lower containsString:@"thermal"] || [lower containsString:@"pacc"] ||
                                     [lower containsString:@"eacc"] || [lower containsString:@"gpu"] ||
                                     [lower containsString:@"cpu"];
                        if (expanded && (standard || label)) {
                            [inventory addObject:[NSString stringWithFormat:@"%@ [%@] page=0x%X usage=0x%X", name,key,page,usage]];
                        }
                        // Never interpret arbitrary power/input events as degrees. A nonstandard
                        // service must explicitly advertise a relevant label and a typed event.
                        if (!standard && (!label || !eventType)) continue;
                        CFTypeRef ev = event(service, 15, 0, 0);
                        if (ev && eventType && eventType(ev) != 15) { CFRelease(ev); ev = NULL; }
                        if (!standard && !ev) continue;
                        if (!standard) extra++;

                        NSMutableDictionary *row = [@{@"id": [NSString stringWithFormat:@"hid:%@:%@:%ld", key, name, (long)i],
                                                      @"name": name, @"key": key, @"source": standard ? @"HID temperature event" : @"Expanded HID typed temperature event (experimental)"} mutableCopy];
                        if (ev) {
                            double reading = value(ev, 15u << 16);
                            row[@"raw"] = @(reading);
                            CFRelease(ev);
                        }
                        [rows addObject:row];
                    }
                }
                CFRelease(found);
            }
        }
    }

    ServiceMatching sm = (ServiceMatching)dlsym(handle, "IOServiceMatching");
    GetMatchingService gs = (GetMatchingService)dlsym(handle, "IOServiceGetMatchingService");
    RegistryProperty rp = (RegistryProperty)dlsym(handle, "IORegistryEntryCreateCFProperty");
    ReleaseObject release = (ReleaseObject)dlsym(handle, "IOObjectRelease");
    NSString *registryStatus = @"Registry symbols unavailable";
    NSMutableDictionary *result = [@{@"rows": rows, @"status": status} mutableCopy];
    if (sm && gs && rp && release) {
        CFMutableDictionaryRef query = sm("AppleSmartBattery");
        // IOServiceGetMatchingService consumes query.
        uint32_t service = query ? gs(0, query) : 0;
        registryStatus = @"AppleSmartBattery service not visible";
        if (service) {
            id reading = CFBridgingRelease(rp(service, CFSTR("Temperature"), kCFAllocatorDefault, 0));
            release(service);
            registryStatus = @"Temperature property absent or not numeric";
            if ([reading isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)reading) != CFBooleanGetTypeID()) {
                result[@"registry"] = reading;
                registryStatus = @"Numeric property returned; conversion provisional";
            }
        }
    }
    result[@"registryStatus"] = registryStatus;
    if (expanded) {
        NSMutableArray *visibility = [NSMutableArray array];
        if (sm && gs && release) {
            for (NSString *className in @[@"AppleSMC", @"AppleARMIODevice", @"IOReportHub"]) {
                CFMutableDictionaryRef query = sm(className.UTF8String);
                uint32_t service = query ? gs(0, query) : 0;
                [visibility addObject:[NSString stringWithFormat:@"%@: %@", className, service ? @"visible; access not established" : @"not visible"]];
                if (service) release(service);
            }
        }
        result[@"discovery"] = [NSString stringWithFormat:@"%lu extra typed events. %@. Registry visibility is not sensor access.",
                                (unsigned long)extra, [visibility componentsJoinedByString:@"; "]];
        result[@"inventory"] = inventory;
    } else {
        result[@"discovery"] = @"Standard scan; expanded discovery off";
        result[@"inventory"] = @[];
    }
    return result;
#endif
}
