//
//  activitymonitorApp.swift
//  activitymonitor
//
//  Created by Michael Pawluk on 05/10/2025.
//

import SwiftUI
import Combine
import Darwin

class Monitor: ObservableObject {
    @Published var cpuUsage: Double = 0.0
    @Published var memoryUsage: Double = 0.0
    @Published var memoryUsed: UInt64 = 0
    @Published var memoryTotal: UInt64 = 0

    private var timer: Timer?
    private var previousCPUTicks: (
        user: UInt64,
        system: UInt64,
        idle: UInt64,
        nice: UInt64
    )?
    
    init() {
        startMonitoring()
    }
    
    deinit {
        stopMonitoring()
    }
    
    func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateStats()
        }
    }

    private func updateStats() {
        updateCPUUsage()
        updateMemoryUsage()
    }
    
    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    private func updateCPUUsage() {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t!
        var numCpuInfo: mach_msg_type_number_t = 0
        
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCpuInfo)
        guard result == KERN_SUCCESS else {
            return
        }
        
        let cpuLoadInfo = cpuInfo.withMemoryRebound(to: processor_cpu_load_info.self, capacity: Int(numCPUs)) {
            $0
        }
        var totalUser: UInt64 = 0
        var totalSystem: UInt64 = 0
        var totalIdle: UInt64 = 0
        var totalNice: UInt64 = 0
        
        for i in 0..<Int(numCPUs) {
            let info = cpuLoadInfo[i]
            totalUser += UInt64(info.cpu_ticks.0)
            totalSystem += UInt64(info.cpu_ticks.1)
            totalIdle += UInt64(info.cpu_ticks.2)
            totalNice += UInt64(info.cpu_ticks.3)
        }
        
        vm_deallocate(mach_task_self_,
                             vm_address_t(bitPattern: cpuInfo),
                             vm_size_t(Int(numCpuInfo) * MemoryLayout<integer_t>.stride))
        
        if let previous = previousCPUTicks {
            let userDelta = totalUser - previous.user
            let systemDelta = totalSystem - previous.system
            let idleDelta = totalIdle - previous.idle
            let niceDelta = totalNice - previous.nice
            
            let totalDelta = userDelta + systemDelta + idleDelta + niceDelta
            let inUseDelta = userDelta + systemDelta + niceDelta
            
            if totalDelta > 0 {
                let usage = Double(inUseDelta) / Double(totalDelta) * 100.0
                DispatchQueue.main.async {
                    self.cpuUsage = usage
                }
            }
        }
        
        previousCPUTicks = (
            user: totalUser,
            system: totalSystem,
            idle: totalIdle,
            nice: totalNice
        )
    }

    private func updateMemoryUsage() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
           }
        }
        
        guard result == KERN_SUCCESS else {
            return
        }
        
        var size: UInt64 = 0
        var sizeLen = MemoryLayout<UInt64>.size
        
        sysctlbyname("hw.memsize", &size, &sizeLen, nil, 0)
        
        let pageSize = UInt64(vm_page_size)
        
        let active = UInt64(stats.active_count) * pageSize
        let inactive = UInt64(stats.inactive_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        
        let used = active + inactive + wired + compressed
        let total = size
        
        let usage = total > 0 ? Double(used) / Double(total) * 100.0 : 0.0
        
        DispatchQueue.main.async {
            self.memoryUsage = usage
            self.memoryUsed = used
            self.memoryTotal = total
        }
    }
}

@main
struct activitymonitorApp: App {
    @StateObject private var monitor = Monitor()
    
    var body: some Scene {
        MenuBarExtra {
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        } label: {
            Text(String(format: "MEM %.0f%% | CPU %.0f%%", monitor.memoryUsage, monitor.cpuUsage))
        }
    }
}
