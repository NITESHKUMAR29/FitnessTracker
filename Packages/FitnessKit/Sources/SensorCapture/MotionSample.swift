import Foundation

/// One device-motion sample as delivered by Core Motion.
///
/// `timestamp` is the sample's own delivered timestamp (seconds since device boot,
/// monotonic), never the time the handler ran. Channels are Float32 to keep chunks small.
public struct MotionSample: Sendable, Equatable {
    public var timestamp: Double
    public var userAcceleration: Vector3
    public var gravity: Vector3
    public var rotationRate: Vector3
    public var attitude: Quaternion

    public init(timestamp: Double, userAcceleration: Vector3, gravity: Vector3, rotationRate: Vector3, attitude: Quaternion) {
        self.timestamp = timestamp
        self.userAcceleration = userAcceleration
        self.gravity = gravity
        self.rotationRate = rotationRate
        self.attitude = attitude
    }

    /// Channel layout of every sample in a chunk, in storage order.
    public static let channels = ["user_accel_xyz", "gravity_xyz", "gyro_xyz", "attitude_wxyz"]
    /// Number of Float32 values per sample (3 + 3 + 3 + 4).
    public static let scalarCount = 13

    var scalars: [Float] {
        [userAcceleration.x, userAcceleration.y, userAcceleration.z,
         gravity.x, gravity.y, gravity.z,
         rotationRate.x, rotationRate.y, rotationRate.z,
         attitude.w, attitude.x, attitude.y, attitude.z]
    }

    init(timestamp: Double, scalars s: [Float]) {
        self.init(
            timestamp: timestamp,
            userAcceleration: Vector3(s[0], s[1], s[2]),
            gravity: Vector3(s[3], s[4], s[5]),
            rotationRate: Vector3(s[6], s[7], s[8]),
            attitude: Quaternion(w: s[9], x: s[10], y: s[11], z: s[12])
        )
    }
}

public struct Vector3: Sendable, Equatable, Codable {
    public var x: Float
    public var y: Float
    public var z: Float

    public init(_ x: Float, _ y: Float, _ z: Float) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vector3(0, 0, 0)
}

public struct Quaternion: Sendable, Equatable, Codable {
    public var w: Float
    public var x: Float
    public var y: Float
    public var z: Float

    public init(w: Float, x: Float, y: Float, z: Float) {
        self.w = w
        self.x = x
        self.y = y
        self.z = z
    }

    public static let identity = Quaternion(w: 1, x: 0, y: 0, z: 0)
}
