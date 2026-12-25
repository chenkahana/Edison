// Test harness, guest only: adds a second display until stdin closes. vdisp w h hidpi x y
#import <AppKit/AppKit.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned hiDPI; @property(retain) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue; @property(retain) NSString *name; @property unsigned maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum; @property CGSize sizeInMillimeters; @property(copy) void (^terminationHandler)(id, id);
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d; - (BOOL)applySettings:(CGVirtualDisplaySettings *)s; @property(readonly) CGDirectDisplayID displayID;
@end
int main(int c, char **v) { @autoreleasepool { CGDirectDisplayID was=CGMainDisplayID();
 unsigned w=atoi(v[1]),h=atoi(v[2]),hi=atoi(v[3]);
 CGVirtualDisplayDescriptor *d=[NSClassFromString(@"CGVirtualDisplayDescriptor") new]; d.queue=dispatch_get_main_queue(); d.name=@"Test"; d.maxPixelsWide=w; d.maxPixelsHigh=h; d.sizeInMillimeters=CGSizeMake(600,340); d.productID=0x1234; d.vendorID=0x3456; {unsigned k=77; for(int i=1;i<c;i++) for(char *p=v[i];*p;p++) k=k*31+*p; d.serialNum=k; d.productID=k&0xffff;}
 CGVirtualDisplay *x=[[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
 CGVirtualDisplaySettings *s=[NSClassFromString(@"CGVirtualDisplaySettings") new]; s.hiDPI=hi; NSMutableArray *ms=[NSMutableArray arrayWithObject:[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60]]; if(hi)[ms addObject:[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w/2 height:h/2 refreshRate:60]]; s.modes=ms;
 printf("apply %d id %u\n",[x applySettings:s],x.displayID); sleep(2);
 { unsigned want=hi?w/2:w; NSArray *all=CFBridgingRelease(CGDisplayCopyAllDisplayModes(x.displayID,(__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes:@YES})); int ok=0; for(id o in all){CGDisplayModeRef m=(__bridge CGDisplayModeRef)o; printf("mode %zu (%zu px)\n",CGDisplayModeGetWidth(m),CGDisplayModeGetPixelWidth(m)); if(!ok && CGDisplayModeGetWidth(m)==want && CGDisplayModeGetPixelWidth(m)==w){printf("set mode %d\n",CGDisplaySetDisplayMode(x.displayID,m,NULL)); ok=1;}} sleep(2);}
 if(c>6){CGDisplayConfigRef r; CGBeginDisplayConfiguration(&r); CGConfigureDisplayOrigin(r,x.displayID,0,0); if(strcmp(v[6],"below")==0) CGConfigureDisplayOrigin(r,was,0,hi?h/2:h); else CGConfigureDisplayOrigin(r,was,hi?w/2:w,0); printf("main %d\n",CGCompleteDisplayConfiguration(r,kCGConfigureForSession)); sleep(2);} else if(c>5){CGDisplayConfigRef r; CGBeginDisplayConfiguration(&r); CGConfigureDisplayOrigin(r,x.displayID,atoi(v[4]),atoi(v[5])); printf("move %d\n",CGCompleteDisplayConfiguration(r,kCGConfigureForSession)); sleep(1);}
 CGDirectDisplayID ids[8]; unsigned n; CGGetActiveDisplayList(8,ids,&n); for(unsigned i=0;i<n;i++){CGRect b=CGDisplayBounds(ids[i]); printf("display %u %g %g %g %g px %zu main %d\n",ids[i],b.origin.x,b.origin.y,b.size.width,b.size.height,CGDisplayModeGetPixelWidth(CGDisplayCopyDisplayMode(ids[i])),CGDisplayIsMain(ids[i]));} fflush(stdout);
 dispatch_source_t q=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,0,0,dispatch_get_main_queue()); dispatch_source_set_event_handler(q,^{char b[8]; if(read(0,b,8)<=0) exit(0);}); dispatch_resume(q); [[NSRunLoop mainRunLoop] run]; } }
