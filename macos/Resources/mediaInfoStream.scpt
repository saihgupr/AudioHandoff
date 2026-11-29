use framework "AppKit"

-- Long-lived now-playing sensor.
--
-- On current macOS the MediaRemote now-playing dictionary is only returned to
-- the Apple-signed osascript process, so the Mac companion runs this script
-- once and consumes its stderr stream. Each tick prints one line:
--
--   Playing: <title> - <album> - <artist> | <app>
--   Paused:  <title> - <album> - <artist> | <app>
--   Nothing is playing
--
-- Keeping the process alive means the framework is loaded once and the
-- AppleScript bridge is compiled once, instead of paying ~160 ms of process
-- startup for every poll.

on run argv
	set tick to 2.0
	set heartbeatPath to ""
	try
		if (count of argv) > 0 then set tick to (item 1 of argv) as real
		if (count of argv) > 1 then set heartbeatPath to (item 2 of argv) as text
	end try

	set mr to current application's NSBundle's bundleWithPath:"/System/Library/PrivateFrameworks/MediaRemote.framework/"
	mr's load()
	set req to current application's NSClassFromString("MRNowPlayingRequest")

	repeat
		-- Quit if the companion app stopped touching its heartbeat, so a
		-- crashed or force-quit app cannot leave this sensor polling forever.
		if heartbeatPath ≠ "" then
			set fm to current application's NSFileManager's defaultManager()
			set attrs to fm's attributesOfItemAtPath:heartbeatPath |error|:(missing value)
			if attrs is missing value then exit repeat
			set modDate to attrs's objectForKey:"NSFileModificationDate"
			if modDate is missing value then exit repeat
			if -(modDate's timeIntervalSinceNow()) > 30 then exit repeat
		end if

		try
			log my sanitize(my getMediaInfo(req))
		on error errMsg
			log "ERROR " & my sanitize(errMsg as text)
		end try
		delay tick
	end repeat
end run

on getMediaInfo(req)
	set appName to "Unknown App"
	try
		set playerPath to req's localNowPlayingPlayerPath()
		if playerPath is not missing value then
			set client to playerPath's client()
			if client is not missing value then
				try
					set appName to client's displayName()
				on error
					try
						set appName to client's bundleIdentifier()
					on error
						set appName to "Media App"
					end try
				end try
			end if
		end if
	end try

	-- With nothing playing, localNowPlayingItem() returns missing value;
	-- asking that for its nowPlayingInfo() would throw, so treat it as idle.
	set infoDict to missing value
	try
		set theItem to req's localNowPlayingItem()
		if theItem is not missing value then set infoDict to theItem's nowPlayingInfo()
	end try

	if infoDict is not missing value then
		set title to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoTitle") as text
		set album to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoAlbum") as text
		set artist to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoArtist") as text
		set playbackRate to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoPlaybackRate") as real

		if playbackRate > 0 then
			return "Playing: " & title & " - " & album & " - " & artist & " | " & appName
		else if title ≠ "" then
			return "Paused: " & title & " - " & album & " - " & artist & " | " & appName
		end if
	end if
	return "Nothing is playing"
end getMediaInfo

-- The reader is line-based, so a title containing a newline would desync it.
on sanitize(t)
	set saved to AppleScript's text item delimiters
	set AppleScript's text item delimiters to {linefeed, return, character id 8232, character id 8233}
	set parts to text items of t
	set AppleScript's text item delimiters to " "
	set t to parts as text
	set AppleScript's text item delimiters to saved
	return t
end sanitize
