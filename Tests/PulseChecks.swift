import Foundation

func pulseChecks() {
    func point(_ pid:Int32, _ parent:Int32, _ cpu:UInt64, _ mem:UInt64, start:UInt64 = 10, user:UInt32 = 501) -> ProcessPoint {
        ProcessPoint(key: ProcessKey(pid:pid,start:start), ppid:parent, uid:user, name:"worker-\(pid)", nanos:cpu, rss:mem)
    }
    func frame(_ i:UInt64) -> ProcessFrame {
        ProcessFrame(time:Double(i*2),points:[
            point(2,1,100_000_000*i,101),point(3,2,2_500_000_000*i,199),
            point(4,3,400_000_000*i,100),point(5,2,20_000_000*i,501),
            point(6,5,0,1), point(7,2,0,3,start:5), point(8,2,0,5,user:0),
            point(9,10,0,1),point(10,9,0,1),point(11,1,500_000_000*i,1,start:i+40)
        ])
    }
    let apps = [Int32(2),5].map { pid in
        AppTarget(key:ProcessKey(pid:pid,start:10),name:"App\(pid)",bundleID:"local.test.\(pid)",path:"/Applications/Sample.app",blocked:nil)
    }
    var r = Rankings.measure(frame(0),after:nil,targets:apps)
    precondition(!r.sampled && r.apps.allSatisfy { $0.cpu == nil })
    for i in UInt64(1)...3 {
        r = Rankings.measure(frame(i),after:frame(i-1),targets:apps,last:r)
        let byCPU = PulseRow.order(r.apps,by:.cpu)
        precondition(byCPU.count == 2 && byCPU[0].cpu == 150 && byCPU[0].rss == 400)
        precondition(byCPU[0].children.count == 3 && byCPU[0].matches("worker-4"))
        precondition(byCPU[0].hot == (i==3))
        precondition(PulseRow.order(r.apps,by:.memory)[0].rss == 502)
        precondition(r.processes.first { $0.id.pid == 11 }!.cpu == nil)
        precondition(r.processes.filter { $0.id.pid > 6 }.allSatisfy { $0.owner == nil && $0.target == nil })
        precondition(r.processes.first { $0.id.pid == 4 }!.target == nil)
    }
    let slept = Rankings.measure(frame(20),after:frame(3),targets:apps,last:r)
    precondition(!slept.sampled && !slept.apps.contains(where:\.hot))
    let retry = Rankings.measure(frame(3),after:frame(3),targets:apps)
    precondition(!retry.sampled)
}
