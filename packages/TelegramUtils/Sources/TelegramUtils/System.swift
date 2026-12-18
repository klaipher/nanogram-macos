import Cocoa
import AVFoundation
import SwiftSignalKit
import TelegramCore

import TGUIKit
import Postbox
import CoreMediaIO
import Localization
#if SHARE
import TelegramThemeShare
#else
import TelegramTheme
#endif


#if NANOGRAM
public let appName = "Nanogram"
#else
public let appName = "Telegram"
#endif
public let kMediaImageExt = "jpg";
public let kMediaGifExt = "mov";
public let kMediaVideoExt = "mp4";



public var systemAppearance: NSAppearance {
    if #available(OSX 10.14, *) {
        return NSApp.effectiveAppearance
    } else {
        return NSAppearance.current
    }
}




public func proccessEntriesWithoutReverse<T,R>(_ left:[R]?,right:[R],_ convertEntry:@escaping (R) -> T) -> ([Int],[(Int,T)],[(Int,T)]) where R:Comparable, R:Identifiable {
    return proccessEntries(false, left, right: right, convertEntry)
}

public func proccessEntries<T,R>(_ left:[R]?,right:[R],_ convertEntry:@escaping (R) -> T) -> ([Int],[(Int,T)],[(Int,T)]) where R:Comparable, R:Identifiable {
    return proccessEntries(true, left, right: right, convertEntry)
}

fileprivate func proccessEntries<T,R>(_ reverse:Bool = true, _ left:[R]?,right:[R],_ convertEntry:@escaping (R) -> T) -> ([Int],[(Int,T)],[(Int,T)]) where R:Comparable, R:Identifiable {
    if let left = left  {
        
        let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: left, rightList: right)
        
        var insertedItems:[(Int,T)] = []
        var updatedItems:[(Int,T)] = []
        
        var newItems:[R.T:T] = [:]
        
        for (idx, entry, _) in indicesAndItems {
            let item:T = newItems[entry.stableId] ?? convertEntry(entry)
            newItems[entry.stableId] = item
            insertedItems.append((idx,item))
        }
        
        for (idx, entry, _) in updateIndices {
            let item:T = newItems[entry.stableId] ?? convertEntry(entry)
            newItems[entry.stableId] = item
            updatedItems.append((idx,item))
        }
        
        
        let removed = reverse ? reverseIndexList(deleteIndices, left.count) : deleteIndices
        let inserted = reverse ? reverseIndexList(insertedItems, left.count, right.count) : insertedItems
        let updated = reverse ? reverseIndexList(updatedItems, left.count, right.count) : updatedItems
        
        if !(removed.count > 0 || inserted.count > 0 || updated.count > 0) {
            assert(left == right)
        }
        
        return (removed,inserted,updated)
    } else {
        
        var list:[(Int,T)] = []
        
        for entry in (reverse ? right.reversed() : right) {
            list.append((list.count,convertEntry(entry)))
        }
        
        return ([],list,[])
        
    }
}




@available(macOS 10.15, *)
func captureDeviceTypes(for mediaType: AVMediaType) -> [AVCaptureDevice.DeviceType] {
    var types: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
        switch mediaType {
        case .audio:
            return [.microphone, .external]
        case .video:
            types = [.builtInWideAngleCamera, .external, .continuityCamera]
        case .muxed:
            return [.external]
        default:
            return []
        }
    } else {
        switch mediaType {
        case .audio:
            return [.builtInMicrophone, .externalUnknown]
        case .video:
            types = [.builtInWideAngleCamera, .externalUnknown]
        case .muxed:
            return [.externalUnknown]
        default:
            return []
        }
    }
    if #available(macOS 13.0, *) {
        types.append(.deskViewCamera)
    }
    return types
}

public func captureDevices(for mediaType: AVMediaType) -> [AVCaptureDevice] {
    if #available(macOS 10.15, *) {
        let types = captureDeviceTypes(for: mediaType)
        guard !types.isEmpty else { return [] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: mediaType, position: .unspecified).devices
    } else {
        return AVCaptureDevice.devices(for: mediaType)
    }
}

public func DALDevices() -> [AVCaptureDevice] {
    let video = captureDevices(for: .video)
    let muxed:[AVCaptureDevice] = captureDevices(for: .muxed) //[]//
    // && $0.hasMediaType(.video)
    
    
    return (video + muxed).filter { $0.isConnected && !$0.isSuspended }
}

public func shouldBeMirrored(_ device: AVCaptureDevice) -> Bool {
    
    if !device.hasMediaType(.video) {
        return false
    }
    
    var latency_pa = CMIOObjectPropertyAddress(
               mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyLatency),
               mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
               mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
           )
    var dataSize = UInt32(0)
    
    let id = device.value(forKey: "_connectionID") as? CMIOObjectID

    if let id = id {
        if CMIOObjectGetPropertyDataSize(id, &latency_pa, 0, nil, &dataSize) == OSStatus(kCMIOHardwareNoError) {
            return false
        } else {
           return true
        }
    }
    return true
}





