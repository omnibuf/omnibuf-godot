using Godot;
using OmniBuf;

namespace OmniBuf.Godot;

/// <summary>
/// Compact OmniBuf-annotated DTOs matching Godot math value types for Godot .NET (C#) projects.
/// Pair these records with the official <c>OmniBuf</c> NuGet package.
/// </summary>
[OmniBufMessage(TypeName = "godot.Vector2")]
public readonly record struct OmniVector2(
    [property: OmniBufField(1, Name = "x")] float X,
    [property: OmniBufField(2, Name = "y")] float Y)
{
    public static OmniVector2 FromGodot(Vector2 v) => new(v.X, v.Y);
    public Vector2 ToGodot() => new(X, Y);
}

[OmniBufMessage(TypeName = "godot.Vector3")]
public readonly record struct OmniVector3(
    [property: OmniBufField(1, Name = "x")] float X,
    [property: OmniBufField(2, Name = "y")] float Y,
    [property: OmniBufField(3, Name = "z")] float Z)
{
    public static OmniVector3 FromGodot(Vector3 v) => new(v.X, v.Y, v.Z);
    public Vector3 ToGodot() => new(X, Y, Z);
}

[OmniBufMessage(TypeName = "godot.Quaternion")]
public readonly record struct OmniQuaternion(
    [property: OmniBufField(1, Name = "x")] float X,
    [property: OmniBufField(2, Name = "y")] float Y,
    [property: OmniBufField(3, Name = "z")] float Z,
    [property: OmniBufField(4, Name = "w")] float W)
{
    public static OmniQuaternion FromGodot(Quaternion q) => new(q.X, q.Y, q.Z, q.W);
    public Quaternion ToGodot() => new(X, Y, Z, W);
}

[OmniBufMessage(TypeName = "godot.Color")]
public readonly record struct OmniColor(
    [property: OmniBufField(1, Name = "r")] float R,
    [property: OmniBufField(2, Name = "g")] float G,
    [property: OmniBufField(3, Name = "b")] float B,
    [property: OmniBufField(4, Name = "a")] float A)
{
    public static OmniColor FromGodot(Color c) => new(c.R, c.G, c.B, c.A);
    public Color ToGodot() => new(R, G, B, A);
}
