import UIKit
import MetalKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.sceneClass = UIWindowScene.self
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = DemoController()
        window = w
        w.makeKeyAndVisible()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        (window?.rootViewController as? DemoController)?.suspendRendering()
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? DemoController)?.resumeFromBackground()
    }
}

final class DemoController: UIViewController, UIGestureRecognizerDelegate {
    private var metal: MTKView!
    private var renderer: Renderer?
    private let hud=UILabel()
    private let status=UILabel()
    private let mode=UISegmentedControl(items:["Raster","Metal RT"])
    private let resolution=UISegmentedControl(items:["360","480","540","720"])
    private var resumeButton: UIButton!
    private var sunButton: UIButton!
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor=UIColor(red:0.06,green:0.10,blue:0.14,alpha:1)
        guard let device=MTLCreateSystemDefaultDevice() else {
            let l=UILabel(frame:view.bounds);l.autoresizingMask=[.flexibleWidth,.flexibleHeight];l.text="No Metal device found.";l.textAlignment = .center;l.textColor = .white;view.addSubview(l);return
        }
        metal=MTKView(frame:view.bounds,device:device)
        metal.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        metal.colorPixelFormat = .bgra8Unorm_srgb
        metal.preferredFramesPerSecond=60;metal.framebufferOnly=true
        metal.isPaused=true;view.addSubview(metal)
        buildUI()
        do {
            let r=try Renderer(view:metal,device:device)
            renderer=r;metal.delegate=r
            r.onHUD={ [weak self] value in self?.hud.text=value }
            r.onError={ [weak self] value in
                self?.status.text="GPU error: "+value
                self?.mode.selectedSegmentIndex=0
                self?.mode.setEnabled(self?.renderer?.readyForRT == true,forSegmentAt:1)
            }
            mode.setEnabled(r.readyForRT,forSegmentAt:1);mode.selectedSegmentIndex=r.useRT ? 1 : 0
            let probe=r.report
            let hardware=probe.apple9 ? "Apple9" : "other GPU family"
            status.text=probe.selfTestPassed ? "\(probe.gpu) • \(hardware) • 3/3 ray tests passed" : "RT unavailable • \(probe.error ?? "self-test not passed")"
            if !r.readyForRT && probe.selfTestPassed {status.text="Ray test passed; scene RT unavailable • "+(probe.error ?? "unknown")}
            metal.isPaused=false
        } catch { status.text="Startup error: "+error.localizedDescription;hud.text="Renderer not started. Export unavailable.";mode.isEnabled=false }
        let orbit=UIPanGestureRecognizer(target:self,action:#selector(orbit(_:)))
        orbit.maximumNumberOfTouches=1;orbit.delegate=self;metal.addGestureRecognizer(orbit)
        let pan=UIPanGestureRecognizer(target:self,action:#selector(pan(_:)))
        pan.minimumNumberOfTouches=2;pan.maximumNumberOfTouches=2;pan.delegate=self;metal.addGestureRecognizer(pan)
        let pinch=UIPinchGestureRecognizer(target:self,action:#selector(pinch(_:)))
        pinch.delegate=self;metal.addGestureRecognizer(pinch)
    }
    private func button(_ title:String,_ action:Selector)->UIButton {
        var config=UIButton.Configuration.filled();config.title=title
        config.baseBackgroundColor=UIColor(red:0.16,green:0.22,blue:0.29,alpha:1)
        config.baseForegroundColor = .white;config.cornerStyle = .medium
        let b=UIButton(configuration:config);b.addTarget(self,action:action,for:.touchUpInside);return b
    }
    func suspendRendering() {
        metal?.isPaused = true
    }
    func resumeFromBackground() {
        guard let r = renderer, !r.thermalPaused else { return }
        r.resetStats()
        metal?.isPaused = false
    }
    private func buildUI() {
        for l in [hud,status] {l.textColor = .white;l.numberOfLines=2;l.font = .monospacedSystemFont(ofSize:11,weight:.medium)}
        hud.text="Initializing Metal…";status.text="VoxelRT 0.1"
        let panel=UIStackView(arrangedSubviews:[status,hud]);panel.axis = .vertical;panel.spacing=3
        panel.isLayoutMarginsRelativeArrangement=true;panel.layoutMargins=UIEdgeInsets(top:7,left:10,bottom:7,right:10)
        panel.backgroundColor=UIColor.black.withAlphaComponent(0.70);panel.layer.cornerRadius=10
        panel.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(panel)
        for s in [mode,resolution] {
            s.selectedSegmentTintColor=UIColor(red:0.22,green:0.43,blue:0.55,alpha:1)
            s.backgroundColor=UIColor.black.withAlphaComponent(0.75)
            s.setTitleTextAttributes([.foregroundColor:UIColor.white],for:.normal)
            s.setTitleTextAttributes([.foregroundColor:UIColor.white],for:.selected)
        }
        mode.selectedSegmentIndex=0;resolution.selectedSegmentIndex=1
        mode.addTarget(self,action:#selector(changeMode),for:.valueChanged)
        resolution.addTarget(self,action:#selector(changeResolution),for:.valueChanged)
        let reset=button("Reset",#selector(resetCamera))
        sunButton=button("Sun: Auto",#selector(toggleSun))
        resumeButton=button("Resume",#selector(resume))
        let export=button("Export",#selector(exportLogs(_:)))
        let bar=UIStackView(arrangedSubviews:[mode,resolution,sunButton,reset,resumeButton,export])
        bar.axis = .horizontal;bar.spacing=6;bar.distribution = .fillProportionally
        // Compact controls stay inside the safe area, independent of the Dynamic Island.
        bar.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(bar)
        let hint=UILabel();hint.text="Drag: orbit   •   Pinch: zoom   •   Two fingers: pan"
        hint.textColor = .white;hint.font = .systemFont(ofSize:11,weight:.medium)
        hint.backgroundColor=UIColor.black.withAlphaComponent(0.6);hint.textAlignment = .center
        hint.layer.cornerRadius=6;hint.clipsToBounds=true;hint.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(hint)
        let safe=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:8),panel.topAnchor.constraint(equalTo:safe.topAnchor,constant:5),
            panel.trailingAnchor.constraint(lessThanOrEqualTo:safe.trailingAnchor,constant:-8),
            bar.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:8),bar.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-8),
            bar.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-4),bar.heightAnchor.constraint(greaterThanOrEqualToConstant:36),
            hint.centerXAnchor.constraint(equalTo:view.centerXAnchor),hint.bottomAnchor.constraint(equalTo:bar.topAnchor,constant:-5),
            hint.widthAnchor.constraint(lessThanOrEqualTo:safe.widthAnchor,constant:-16),hint.heightAnchor.constraint(equalToConstant:20)
        ])
    }
    @objc private func changeMode() {renderer?.useRT=mode.selectedSegmentIndex==1;renderer?.resetStats()}
    @objc private func changeResolution() {renderer?.internalHeight=[360,480,540,720][max(0,resolution.selectedSegmentIndex)];renderer?.resetStats()}
    @objc private func resetCamera(){renderer?.resetCamera()}
    @objc private func toggleSun(){
        guard let r=renderer else{return};r.animatedSun.toggle()
        var c=sunButton.configuration;c?.title=r.animatedSun ? "Sun: Auto" : "Sun: Fixed";sunButton.configuration=c
    }
    @objc private func resume() {
        guard let r=renderer else{return}
        let t=ProcessInfo.processInfo.thermalState
        guard t != .serious && t != .critical else {hud.text="Still thermally limited. Wait until the device cools.";return}
        r.thermalPaused=false;r.resetStats();metal.isPaused=false
    }
    @objc private func exportLogs(_ sender:UIButton) {
        guard let r=renderer else{return}
        do {
            let urls=try r.export()
            let vc=UIActivityViewController(activityItems:urls,applicationActivities:nil)
            vc.popoverPresentationController?.sourceView=sender
            present(vc,animated:true)
        } catch {status.text="Export error: "+error.localizedDescription}
    }
    @objc private func orbit(_ g:UIPanGestureRecognizer) {let p=g.translation(in:metal);renderer?.orbit(dx:Float(p.x),dy:Float(p.y));g.setTranslation(.zero,in:metal)}
    @objc private func pan(_ g:UIPanGestureRecognizer) {let p=g.translation(in:metal);renderer?.pan(dx:Float(p.x),dy:Float(p.y));g.setTranslation(.zero,in:metal)}
    @objc private func pinch(_ g:UIPinchGestureRecognizer) {renderer?.zoom(Float(g.scale));g.scale=1}
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool {true}
}
