#import "AHMeshManager.h"
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <ifaddrs.h>
#import <net/if.h>

#import <fcntl.h>

#define AH_MESH_PORT 58240

static NSArray<NSString *> *AHGetBroadcastAddresses(void) {
    NSMutableArray *addrs = [NSMutableArray arrayWithObject:@"255.255.255.255"];
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) == 0) {
        struct ifaddrs *temp = interfaces;
        while (temp != NULL) {
            if (temp->ifa_addr && temp->ifa_addr->sa_family == AF_INET) {
                if ((temp->ifa_flags & IFF_UP) && !(temp->ifa_flags & IFF_LOOPBACK)) {
                    if (temp->ifa_addr && temp->ifa_netmask) {
                        struct sockaddr_in *sin_addr = (struct sockaddr_in *)temp->ifa_addr;
                        struct sockaddr_in *sin_mask = (struct sockaddr_in *)temp->ifa_netmask;
                        uint32_t bcastInt = (sin_addr->sin_addr.s_addr & sin_mask->sin_addr.s_addr) | (~sin_mask->sin_addr.s_addr);
                        struct in_addr bcastAddr;
                        bcastAddr.s_addr = bcastInt;
                        char ip[INET_ADDRSTRLEN];
                        inet_ntop(AF_INET, &bcastAddr, ip, INET_ADDRSTRLEN);
                        NSString *str = [NSString stringWithUTF8String:ip];
                        if (str.length > 0 && ![addrs containsObject:str]) {
                            [addrs addObject:str];
                        }
                    }
                }
            }
            temp = temp->ifa_next;
        }
        freeifaddrs(interfaces);
    }
    return addrs;
}

@implementation AHMeshManager {
    int _listenSocket;
    BOOL _isListening;
    dispatch_source_t _readSource;
    dispatch_queue_t _receiveQueue;
    dispatch_queue_t _sendQueue;
    NSMutableSet<NSString *> *_knownPeers;
    NSLock *_peerLock;
    NSMutableSet<NSString *> *_seenMessageIds;
    NSMutableArray<NSString *> *_seenMessageOrder;
}

+ (instancetype)sharedInstance {
    static AHMeshManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
    });
    return sharedInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenSocket = -1;
        _isListening = NO;
        _readSource = nil;
        _receiveQueue = dispatch_queue_create("com.audiohandoff.mesh.recv", DISPATCH_QUEUE_SERIAL);
        _sendQueue = dispatch_queue_create("com.audiohandoff.mesh.send", DISPATCH_QUEUE_SERIAL);
        _knownPeers = [NSMutableSet set];
        _peerLock = [[NSLock alloc] init];
        _seenMessageIds = [NSMutableSet set];
        _seenMessageOrder = [NSMutableArray array];
        // Persist the mesh identity so it survives resprings, reboots and reinstalls
        // of the daemon process. Stored in the same preference domain the tweak and
        // its PreferenceLoader pane use (com.saihgupr.audiohandoff).
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.saihgupr.audiohandoff"];
        NSString *storedDeviceId = [defaults stringForKey:@"deviceId"];
        if (storedDeviceId.length == 0) {
            storedDeviceId = [[NSUUID UUID] UUIDString];
            [defaults setObject:storedDeviceId forKey:@"deviceId"];
            [defaults synchronize];
        }
        _deviceId = storedDeviceId ?: [[NSUUID UUID] UUIDString];
        _deviceName = [[UIDevice currentDevice] name] ?: @"iPhone";
    }
    return self;
}

- (void)startListening {
    dispatch_async(_receiveQueue, ^{
        [self setupSocket];
    });
}

- (void)stopListening {
    _isListening = NO;
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        _readSource = nil;
    }
    if (_listenSocket >= 0) {
        close(_listenSocket);
        _listenSocket = -1;
    }
}

- (void)setupSocket {
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        _readSource = nil;
    }
    if (_listenSocket >= 0) {
        close(_listenSocket);
        _listenSocket = -1;
    }

    _listenSocket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (_listenSocket < 0) {
        NSLog(@"[AudioHandoff:Mesh] Failed to create socket: %d", errno);
        return;
    }

    int reuse = 1;
    setsockopt(_listenSocket, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    setsockopt(_listenSocket, SOL_SOCKET, SO_REUSEPORT, &reuse, sizeof(reuse));

    int broadcast = 1;
    setsockopt(_listenSocket, SOL_SOCKET, SO_BROADCAST, &broadcast, sizeof(broadcast));

    int flags = fcntl(_listenSocket, F_GETFL, 0);
    fcntl(_listenSocket, F_SETFL, flags | O_NONBLOCK);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_len = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons(AH_MESH_PORT);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);

    if (bind(_listenSocket, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        NSLog(@"[AudioHandoff:Mesh] Failed to bind socket on port %d: %d", AH_MESH_PORT, errno);
        close(_listenSocket);
        _listenSocket = -1;
        return;
    }

    _isListening = YES;
    NSLog(@"[AudioHandoff:Mesh] iOS listening for AudioHandoff packets on UDP :%d (kqueue event-driven)", AH_MESH_PORT);

    _readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _listenSocket, 0, _receiveQueue);
    int sock = _listenSocket;
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_readSource, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_isListening) return;

        uint8_t buffer[65535];
        struct sockaddr_in clientAddr;
        socklen_t addrLen = sizeof(clientAddr);

        while (YES) {
            addrLen = sizeof(clientAddr);
            ssize_t bytesRead = recvfrom(sock, buffer, sizeof(buffer), 0, (struct sockaddr *)&clientAddr, &addrLen);
            if (bytesRead <= 0) {
                break;
            }

            NSData *data = [NSData dataWithBytes:buffer length:bytesRead];
            NSString *ipStr = [NSString stringWithUTF8String:inet_ntoa(clientAddr.sin_addr)];

            if (ipStr.length > 0 && ![ipStr isEqualToString:@"127.0.0.1"]) {
                [strongSelf->_peerLock lock];
                [strongSelf->_knownPeers addObject:ipStr];
                [strongSelf->_peerLock unlock];
            }

            NSError *err = nil;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
            if (json && [json isKindOfClass:[NSDictionary class]]) {
                NSString *senderId = json[@"sender"][@"id"];
                if ([senderId isEqualToString:strongSelf->_deviceId]) {
                    continue; // Ignore our own loopback
                }

                // The same packet arrives via global broadcast, subnet broadcast,
                // and unicast. Drop duplicate msg_ids before they reach the
                // coordinator (Android already does this).
                NSString *msgId = json[@"msg_id"];
                if ([msgId isKindOfClass:[NSString class]] && msgId.length > 0) {
                    if ([strongSelf->_seenMessageIds containsObject:msgId]) {
                        continue;
                    }
                    [strongSelf->_seenMessageIds addObject:msgId];
                    [strongSelf->_seenMessageOrder addObject:msgId];
                    if (strongSelf->_seenMessageOrder.count > 300) {
                        NSRange oldRange = NSMakeRange(0, 100);
                        NSArray<NSString *> *oldIds = [strongSelf->_seenMessageOrder subarrayWithRange:oldRange];
                        [strongSelf->_seenMessageIds minusSet:[NSSet setWithArray:oldIds]];
                        [strongSelf->_seenMessageOrder removeObjectsInRange:oldRange];
                    }
                }

                dispatch_async(dispatch_get_main_queue(), ^{
                    [strongSelf.delegate didReceiveMeshMessage:json fromIP:ipStr];
                });
            }
        }
    });

    dispatch_resume(_readSource);
}

- (void)broadcastType:(NSString *)type
       targetHeadphone:(NSString *)headphone
         targetAddress:(NSString *)address
               payload:(NSDictionary *)payload {
    
    NSMutableDictionary *msg = [NSMutableDictionary dictionary];
    msg[@"v"] = @(2);
    msg[@"type"] = type ?: @"STATE";
    msg[@"msg_id"] = [[NSUUID UUID] UUIDString];
    msg[@"timestamp"] = @([[NSDate date] timeIntervalSince1970]);
    msg[@"sender"] = @{
        @"id": _deviceId,
        @"name": _deviceName,
        @"platform": @"ios"
    };
    
    NSMutableDictionary *targetBt = [NSMutableDictionary dictionary];
    if (headphone) targetBt[@"name"] = headphone;
    if (address) targetBt[@"address"] = address;
    msg[@"target_bt"] = targetBt;
    
    if (payload) {
        msg[@"payload"] = payload;
    }

    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:msg options:0 error:&err];
    if (!data) return;

    NSMutableArray<NSString *> *destAddrs = [NSMutableArray arrayWithArray:AHGetBroadcastAddresses()];
    [_peerLock lock];
    for (NSString *peer in _knownPeers) {
        if (![destAddrs containsObject:peer]) {
            [destAddrs addObject:peer];
        }
    }
    [_peerLock unlock];

    dispatch_async(_sendQueue, ^{
        int sendSock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (sendSock < 0) return;

        int broadcast = 1;
        setsockopt(sendSock, SOL_SOCKET, SO_BROADCAST, &broadcast, sizeof(broadcast));

        for (NSString *bcastIP in destAddrs) {
            struct sockaddr_in destAddr;
            memset(&destAddr, 0, sizeof(destAddr));
            destAddr.sin_len = sizeof(destAddr);
            destAddr.sin_family = AF_INET;
            destAddr.sin_port = htons(AH_MESH_PORT);
            destAddr.sin_addr.s_addr = inet_addr([bcastIP UTF8String]);

            ssize_t sent = sendto(sendSock, data.bytes, data.length, 0, (struct sockaddr *)&destAddr, sizeof(destAddr));
            if (![type isEqualToString:@"STATE"]) {
                NSLog(@"[AudioHandoff:Mesh] iOS sent %@ (%ld bytes) -> %@:%d (res: %zd)", type, (long)data.length, bcastIP, AH_MESH_PORT, sent);
            }
        }
        close(sendSock);
    });
}

@end
