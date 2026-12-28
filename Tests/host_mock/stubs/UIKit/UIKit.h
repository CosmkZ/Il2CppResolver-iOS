#pragma once
#import <Foundation/Foundation.h>
// Host-only compile stub: avoid CarbonCore `Component` typedef clashing with Unity namespace.
#define Component UnityComponentHostShim
typedef NSInteger UIUserInterfaceIdiom;
#define UIUserInterfaceIdiomPad 1
#define UIUserInterfaceIdiomPhone 0
@interface UIDevice : NSObject
@property (readonly) UIUserInterfaceIdiom userInterfaceIdiom;
+ (instancetype)currentDevice;
@end
@interface UIScreen : NSObject
@property (readonly) CGRect bounds;
@property (readonly) CGFloat scale;
+ (instancetype)mainScreen;
@end
