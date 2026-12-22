#ifndef MEDIAREMOTE_H
#define MEDIAREMOTE_H

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

typedef NS_ENUM(NSUInteger, MRMediaRemoteCommand) {
    MRMediaRemoteCommandPlay = 0,
    MRMediaRemoteCommandPause = 1,
    MRMediaRemoteCommandTogglePlayPause = 2,
    MRMediaRemoteCommandStop = 3,
    MRMediaRemoteCommandNextTrack = 4,
    MRMediaRemoteCommandPreviousTrack = 5,
    MRMediaRemoteCommandAdvanceShuffleMode = 6,
    MRMediaRemoteCommandAdvanceRepeatMode = 7,
    MRMediaRemoteCommandBeginFastForward = 8,
    MRMediaRemoteCommandEndFastForward = 9,
    MRMediaRemoteCommandBeginRewind = 10,
    MRMediaRemoteCommandEndRewind = 11,
    MRMediaRemoteCommandRewind15Seconds = 12,
    MRMediaRemoteCommandFastForward15Seconds = 13,
    MRMediaRemoteCommandRewind30Seconds = 14,
    MRMediaRemoteCommandFastForward30Seconds = 15,
    MRMediaRemoteCommandToggleRecord = 16,
    MRMediaRemoteCommandSkipForward = 17,
    MRMediaRemoteCommandSkipBackward = 18,
    MRMediaRemoteCommandChangePlaybackRate = 19,
    MRMediaRemoteCommandSeek = 20,
};

void MRMediaRemoteSendCommand(MRMediaRemoteCommand command, id userInfo);
void MRMediaRemoteGetNowPlayingInfo(dispatch_queue_t queue, void (^block)(CFDictionaryRef info));
void MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_queue_t queue, void (^block)(Boolean isPlaying));

extern CFStringRef kMRMediaRemoteNowPlayingInfoDidChangeNotification;
extern CFStringRef kMRMediaRemoteNowPlayingInfoTitle;
extern CFStringRef kMRMediaRemoteNowPlayingInfoArtist;
extern CFStringRef kMRMediaRemoteNowPlayingInfoArtworkData;
extern CFStringRef kMRMediaRemoteNowPlayingInfoDuration;
extern CFStringRef kMRMediaRemoteNowPlayingInfoElapsedTime;

#endif
