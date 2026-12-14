// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit
import OpenHaylouUI

@main
struct OpenHaylouApp: App {
    @State private var store = OpenHaylouDeviceStore()

    var body: some Scene {
        WindowGroup {
            OpenHaylouRootView(store: store)
                .task {
                    #if DEBUG
                    await store.bootstrap(autoConnectSimulated: true)
                    #else
                    await store.bootstrap(autoConnectSimulated: false)
                    #endif
                    store.refreshDiscovery()
                }
        }
    }
}
