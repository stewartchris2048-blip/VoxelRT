"""Portable reference and static checks, not a Swift/MSL compiler."""
from pathlib import Path
import math, plistlib, re, subprocess
ROOT = Path(__file__).resolve().parents[1]
src = ROOT / "Sources"
world = (src / "World.swift").read_text()
shader = (src / "Shaders.metal").read_text()
renderer = (src / "Renderer.swift").read_text()
plist = plistlib.loads((ROOT / "Info.plist").read_bytes())
assert plist["CFBundlePackageType"] == "APPL"
assert "UIInterfaceOrientationLandscapeLeft" in plist["UISupportedInterfaceOrientations"]
assert plist["UIFileSharingEnabled"]
assert plist["UIApplicationSceneManifest"]["UISceneConfigurations"]["UIWindowSceneSessionRoleApplication"][0]["UISceneDelegateClassName"].endswith(".SceneDelegate")
assert "UIWindowSceneDelegate" in (src / "App.swift").read_text()
subprocess.run(["bash", "-n", str(ROOT / "scripts/package-ipa.sh")], check=True)
try:
    import yaml
except ImportError:
    print("SKIP YAML parse (install PyYAML for full checks)")
else:
    project = yaml.safe_load((ROOT / "project.yml").read_text())
    assert project["targets"]["VoxelRT"]["sources"] == ["Sources"]
    wf = yaml.safe_load((ROOT / ".github/workflows/build-ios.yml").read_text())
    assert wf["jobs"]["build"]["runs-on"] == "macos-26"
    assert "workflow_dispatch" in wf.get("on", wf.get(True))
    assert any("xcodebuild" in step.get("run", "") for step in wf["jobs"]["build"]["steps"])
    print("PASS project + Actions YAML")
names = re.findall(r'fn\("([^"]+)"\)', renderer)
for name in names:
    assert re.search(r'\b'+name+r'\s*\(', shader), name
assert len(set(names)) == 8, names
assert "primitive_acceleration_structure scene [[buffer(1)]]" in shader
assert "c.setAccelerationStructure(sceneAS!,bufferIndex:1)" in renderer
assert "scene [[buffer(0)]]" in shader and "enc.setAccelerationStructure(structure,bufferIndex:0)" in renderer
assert "MemoryLayout<Vertex>.stride == 48" in renderer
assert "MemoryLayout<FrameUniforms>.stride == 144" in renderer
print("PASS shader entry points, AS slots, ABI assertions")
def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
faces = re.findall(r'\(Cell\(x:(-?\d+),y:(-?\d+),z:(-?\d+)\),\[([^\]]+)\]\)', world)
assert len(faces)==6
for x,y,z,corners in faces:
    n=tuple(map(int,(x,y,z)))
    points=[tuple(map(int,p)) for p in re.findall(r'SIMD3\((\d+),(\d+),(\d+)\)',corners)]
    assert len(points)==4
    for a,b,c in ((points[0],points[1],points[2]),(points[0],points[2],points[3])):
        assert cross(sub(b,a),sub(c,a))==n,(n,a,b,c)
print("PASS all 12 cube triangles outward wound")
# Reference Moller–Trumbore hit/miss, independent of GPU shader implementation.
def hit(origin, direction, limit):
    a,b,c=(-1,-1,-2),(1,-1,-2),(0,1,-2)
    e1,e2=sub(b,a),sub(c,a)
    p=cross(direction,e2);det=dot(e1,p)
    if abs(det)<1e-8:return None
    s=sub(origin,a);u=dot(s,p)/det
    q=cross(s,e1);v=dot(direction,q)/det;t=dot(e2,q)/det
    return t if 0<=u and 0<=v and u+v<=1 and .001<=t<=limit else None
assert hit((0,0,0),(0,0,-1),10)==2
assert hit((4,0,0),(0,0,-1),10) is None
assert hit((0,0,0),(0,0,-1),1) is None
print("PASS CPU reference hit/miss/range")
# Metal clip depth must map near plane -> 0 and far plane -> 1.
n,f=.15,160
perspective=lambda z: (f/(n-f)*z+n*f/(n-f))/-z
ortho=lambda z: z/(1-120)+1/(1-120)
assert abs(perspective(-n))<1e-7 and abs(perspective(-f)-1)<1e-7
assert abs(ortho(-1))<1e-7 and abs(ortho(-120)-1)<1e-7
print("PASS CPU reference projection depth")
print("PASS plist, packaging shell syntax; no Apple compile/GPU testing performed.")
