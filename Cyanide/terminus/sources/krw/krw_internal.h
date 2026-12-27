#import "terminus_krw.h"
#import "transport.h"
#import "target_profile.h"

NS_ASSUME_NONNULL_BEGIN

// Signed profile va_layout driven address checks. The check may mask tag bits
// on a copy; callers must pass the original pointer to kread/kwrite.
FOUNDATION_EXPORT void KRWSetAddressLayoutProfile(
    const KRWTargetProfile * _Nullable profile);
FOUNDATION_EXPORT BOOL KRWIsCanonicalKernelAddress(uint64_t address);
FOUNDATION_EXPORT BOOL KRWIsCanonicalKernelAddressForProfile(
    uint64_t address, const KRWTargetProfile * _Nullable profile);

@interface KRWContext : NSObject

@property(nonatomic, readonly) uint64_t slide;
@property(nonatomic, readonly) uint64_t runtimeKernelBase;
@property(nonatomic, readonly) uint64_t scratchAddress;
@property(nonatomic, readonly, getter=isReady) BOOL ready;
@property(nonatomic, readonly, getter=isStaged) BOOL staged;
@property(nonatomic, readonly, copy) NSString *lastError;

- (instancetype)initWithLogger:(krw_log_block_t)logger;
- (void)setSuppressLogging:(BOOL)suppress;
- (BOOL)initializeWithError:(NSError **)error;
- (BOOL)zero64AtAddress:(uint64_t)address error:(NSError **)error;
- (BOOL)write64MaxAtAddress:(uint64_t)address
                       value:(uint64_t)value
                       error:(NSError **)error;
- (BOOL)write64AtAddress:(uint64_t)address
                    value:(uint64_t)value
                    error:(NSError **)error;
- (BOOL)read64AtAddress:(uint64_t)address
                   value:(uint64_t * _Nullable)value
                   error:(NSError **)error;

@end

// Methods used by the serialized C API. They stay out of krw.h so callers
// cannot accidentally bypass krw_init/krw_kreadbuf/krw_kwritebuf locking.
@interface KRWContext (InternalAPI)

@property(nonatomic, readwrite, getter=isReady) BOOL ready;
@property(nonatomic, readonly) uint64_t capabilities;
@property(nonatomic, readonly, copy) NSString *profileIdentifier;
@property(nonatomic, readonly) size_t bulkReadWindowSize;
@property(nonatomic, readonly) uint64_t reversibleScratchBase;
@property(nonatomic, readonly) size_t reversibleScratchSize;
@property(nonatomic, readonly) BOOL prefersBulkProof;

- (void)recordAPIEvent:(NSString *)line;
- (BOOL)teardownWithError:(NSError **)error;
- (BOOL)cleanReadAtAddress:(uint64_t)address
                    output:(void *)output
                      size:(size_t)size
                     error:(NSError **)error;
- (BOOL)beginBulkReadSessionWithError:(NSError **)error;
- (BOOL)bulkReadAtAddress:(uint64_t)address
                   output:(void *)output
                     size:(size_t)size
                    error:(NSError **)error;
- (BOOL)observedWrite64AtAddress:(uint64_t)address
                           value:(uint64_t)value
                           error:(NSError **)error;
- (BOOL)write64MaxAtAddress:(uint64_t)address
                       value:(uint64_t)value
                  loadResult:(KRWModelLoadResult * _Nullable * _Nullable)loadResult
                       error:(NSError **)error;
- (BOOL)write64ExactAtAddress:(uint64_t)address
                         value:(uint64_t)value
                         error:(NSError **)error;
- (BOOL)observedWriteBufferAtAddress:(uint64_t)address
                               input:(const void *)input
                                size:(size_t)size
                               error:(NSError **)error;
- (BOOL)runBulkProbeWithError:(NSError **)error;
- (BOOL)supportsStableSocketCarrier;
- (BOOL)isStableSocketCarrierActive;
- (BOOL)openStableSocketCarrierWithError:(NSError **)error;
- (void)markStableSocketCarrierANEStopped;
- (BOOL)socketCarrierReadAtAddress:(uint64_t)address
                           output:(void *)output
                             size:(size_t)size
                            error:(NSError **)error;
- (BOOL)socketCarrierWriteAtAddress:(uint64_t)address
                              input:(const void *)input
                               size:(size_t)size
                              error:(NSError **)error;
- (BOOL)closeStableSocketCarrierWithError:(NSError **)error;
- (BOOL)endBulkReadSessionWithError:(NSError **)error;
- (BOOL)isBulkReadSessionActive;
- (BOOL)cleanWriteAtAddress:(uint64_t)address
                      input:(const void *)input
                       size:(size_t)size
                      error:(NSError **)error;
- (BOOL)quiesceTransportWithTimeout:(NSTimeInterval)timeout
                              error:(NSError **)error;
- (BOOL)runProofWithError:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
