import Foundation
import simd

// All GPU-shared fields use float4 (16-byte stride) to avoid float3 ABI ambiguity.
struct Vertex {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
    var color: SIMD4<Float>
}
struct FrameUniforms {
    var viewProjection: simd_float4x4
    var lightProjection: simd_float4x4
    var sun: SIMD4<Float>
}
func lookAt(_ eye: SIMD3<Float>, _ target: SIMD3<Float>) -> simd_float4x4 {
    let z = simd_normalize(eye - target)
    let x = simd_normalize(simd_cross(SIMD3<Float>(0,1,0), z))
    let y = simd_cross(z,x)
    return simd_float4x4(columns: (
        SIMD4(x.x,y.x,z.x,0), SIMD4(x.y,y.y,z.y,0), SIMD4(x.z,y.z,z.z,0),
        SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
}
func perspective(_ fov: Float, _ aspect: Float, _ n: Float, _ f: Float) -> simd_float4x4 {
    let y = 1 / tan(fov/2), x = y/aspect, z = f/(n-f)
    return simd_float4x4(columns:(SIMD4(x,0,0,0),SIMD4(0,y,0,0),SIMD4(0,0,z,-1),SIMD4(0,0,n*z,0)))
}
func orthographic(_ extent: Float, _ n: Float, _ f: Float) -> simd_float4x4 {
    simd_float4x4(columns:(SIMD4(1/extent,0,0,0),SIMD4(0,1/extent,0,0),
                          SIMD4(0,0,1/(n-f),0),SIMD4(0,0,n/(n-f),1)))
}

struct Cell: Hashable { let x: Int; let y: Int; let z: Int }
enum World {
    static func generate() -> [Vertex] {
        var blocks: [Cell: Int] = [:]
        let size = 36
        for z in 0..<size {
            for x in 0..<size {
                let dx = Float(x)-17.5, dz = Float(z)-17.5
                let ridge = 2.1*sin(Float(x)*0.25) + 1.6*cos(Float(z)*0.29) + 0.8*sin(Float(x+z)*0.52)
                let plaza = abs(dx) < 8 && abs(dz) < 7
                let h = plaza ? 2 : max(1,min(7,Int(4+ridge)))
                for y in 0...h { blocks[Cell(x:x,y:y,z:z)] = y == h ? (plaza ? 3 : 1) : 2 }
            }
        }
        // Original architecture: staggered amber columns, a bridge and a teal sculpture.
        for x in [10, 16, 22, 28] {
            for y in 3...9 { for z in 14...15 { blocks[Cell(x:x,y:y,z:z)] = 4 } }
        }
        for x in 10...28 { for z in 14...15 { blocks[Cell(x:x,y:9,z:z)] = 4 } }
        for x in 13...21 { for z in 22...25 {
            let h = 3 + max(0,4-abs(x-17))
            for y in 3...h { blocks[Cell(x:x,y:y,z:z)] = 5 }
        }}
        let palette: [SIMD3<Float>] = [
            SIMD3(0,0,0), SIMD3(0.24,0.47,0.32), SIMD3(0.31,0.25,0.20),
            SIMD3(0.48,0.43,0.33), SIMD3(0.78,0.43,0.15), SIMD3(0.12,0.45,0.52)
        ]
        // Face normals, then 4 corners on a unit cube. No hidden internal faces.
        let faces: [(Cell, [SIMD3<Float>])] = [
            (Cell(x:1,y:0,z:0),[SIMD3(1,0,0),SIMD3(1,1,0),SIMD3(1,1,1),SIMD3(1,0,1)]),
            (Cell(x:-1,y:0,z:0),[SIMD3(0,0,1),SIMD3(0,1,1),SIMD3(0,1,0),SIMD3(0,0,0)]),
            (Cell(x:0,y:1,z:0),[SIMD3(0,1,1),SIMD3(1,1,1),SIMD3(1,1,0),SIMD3(0,1,0)]),
            (Cell(x:0,y:-1,z:0),[SIMD3(0,0,0),SIMD3(1,0,0),SIMD3(1,0,1),SIMD3(0,0,1)]),
            (Cell(x:0,y:0,z:1),[SIMD3(1,0,1),SIMD3(1,1,1),SIMD3(0,1,1),SIMD3(0,0,1)]),
            (Cell(x:0,y:0,z:-1),[SIMD3(0,0,0),SIMD3(0,1,0),SIMD3(1,1,0),SIMD3(1,0,0)])
        ]
        var out: [Vertex] = []
        for c in blocks.keys.sorted(by:{ ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) }) {
            let material = blocks[c]!
            let shade = 0.88 + Float((c.x*31+c.y*17+c.z*13)%23)/100
            let col = palette[material]*shade
            let base = SIMD3<Float>(Float(c.x)-18,Float(c.y),Float(c.z)-18)
            for (d,corners) in faces {
                if blocks[Cell(x:c.x+d.x,y:c.y+d.y,z:c.z+d.z)] != nil { continue }
                let n = SIMD4<Float>(Float(d.x),Float(d.y),Float(d.z),0)
                for i in [0,1,2,0,2,3] {
                    let p = base + corners[i]
                    out.append(Vertex(position:SIMD4(p.x,p.y,p.z,1), normal:n,color:SIMD4(col.x,col.y,col.z,1)))
                }
            }
        }
        return out
    }
}
