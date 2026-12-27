#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    const char *identifier;
    const char *machine;
    const char *build;
    // Runtime-sealed public API surface for this exact profile.
    uint64_t capabilities;

    // The disclosure validates its exact kernelcache against the running
    // build, then this profile independently seals the expected static base.
    uint64_t staticKernelBase;
    uint64_t imageSize;
    uint64_t traceRingBase;
    uint64_t traceRingCounter;
    uint64_t scratchBase;
    uint64_t scratchSize;
    uint64_t textExecBase;
    uint64_t textExecProbeSize;
    uint64_t hostVMInfo64ControlBase;
    uint64_t hostVMInfo64DataBase;
    size_t hostVMInfo64Size;
    // Exact-build host_statistics64 cache record used for bounded bulk
    // copyout. Zero disables the cache-pointer backend for that profile.
    uint64_t bulkReadControlBase;
    uint64_t bulkReadDataBase;
    uint32_t bulkReadFlavor;
    uint32_t bulkReadCount;
    // A second frozen cache observes bulkReadControlBase+0x18 as data. This
    // acknowledges each primary-pointer store before it can be dereferenced.
    uint64_t bulkReadAckControlBase;
    uint64_t bulkReadAckDataBase;
    uint32_t bulkReadAckFlavor;
    uint32_t bulkReadAckCount;
    // Optional base of the post-parser {auxiliary, read-envelope} pointer
    // pair.  Zero means the target's caller uses the legacy pair below.
    uint32_t readPostObjectLinkOffset;
    uint32_t readSinkLowPlane;
    uint32_t readSinkHighPlane;
    uint32_t hwxCPUSubtype;

    const char *readTemplate;
    size_t readTemplateSize;
    const char *readTemplateSHA256;
    const char *writeTemplate;
    size_t writeTemplateSize;
    const char *writeTemplateSHA256;
    uint32_t writeLowPlane;
    uint32_t writeHighPlane;
    uint32_t exactBindVectorOffset;
    const char *exactWriteTemplate;
    size_t exactWriteTemplateSize;
    const char *exactWriteTemplateSHA256;
    const char *zeroTemplate;
    size_t zeroTemplateSize;
    const char *zeroTemplateSHA256;
    uint32_t zeroMapCount;

    // Carrier object offsets, read from the signed profile's carrier_offsets.
    // Zero falls back to the legacy 24B156 constants in the socket probe.
    uint32_t carrierProcRO;
    uint32_t carrierProcROPrTask;
    uint32_t carrierTaskMap;
    uint32_t carrierVMMapPmap;
    uint32_t carrierProcFdOfiles;
    uint32_t carrierFileprocFpGlob;
    uint32_t carrierFileglobSocket;
    uint32_t carrierSocketRcvQueue;
    uint32_t carrierSocketRcvTail;
    uint32_t carrierSocketRcvFlags;
    uint32_t carrierPmapRootTte;
    uint32_t carrierPmapRootTtep;

    // va_layout from the signed profile. vaBits == 0 keeps the legacy
    // 39-bit canonical check; range checks normalize a copy and never
    // rewrite the address handed to kread/kwrite.
    uint8_t vaBits;
    uint8_t vaTagBits;
    uint8_t vaTagShift;
    uint8_t vaPreserveTag;
    uint8_t vaTopByteTag;
    uint64_t vaMask;
    uint64_t vaSignBit;
    uint64_t vaSignExtendMask;
    uint64_t vaTagMask;
    uint64_t vaRangeStart0;
    uint64_t vaRangeEnd0;
    uint64_t vaRangeStart1;
    uint64_t vaRangeEnd1;
} KRWTargetProfile;

FOUNDATION_EXPORT const KRWTargetProfile *_Nullable
KRWTargetProfileFind(NSString *machine, NSString *build);

FOUNDATION_EXPORT NSString *KRWTargetProfileName(const KRWTargetProfile *profile);

NS_ASSUME_NONNULL_END
