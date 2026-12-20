//
//  NestoryApp.swift
//  Nestory-iOS
//
//  Created by Junlai on 30/11/2026.
//

import SwiftUI

@main
struct NestoryApp: App {
    @UIApplicationDelegateAdaptor(BackupAppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
