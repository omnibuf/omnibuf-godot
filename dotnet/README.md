# Godot .NET (C#) Integration

Godot .NET projects can install the official `OmniBuf` NuGet package directly from [`omnibuf-cs`](https://github.com/omnibuf/omnibuf-cs):

```bash
dotnet add package OmniBuf
```

## Math Type Converters

`GodotOmniBufConverters.cs` defines `[OmniBufMessage]` value-type wrappers for `Vector2`, `Vector3`, `Quaternion`, and `Color`. Their field numbers (`1..4` as `float32`) match `OmniBufVariant.encode_vector2`, `encode_vector3`, `encode_quaternion`, and `encode_color` in `addons/omnibuf/omnibuf_variant.gd`, so packets cross the GDScript and C# boundary without custom translation code.

```csharp
using Godot;
using OmniBuf;
using OmniBuf.Godot;

[OmniBufMessage(TypeName = "PlayerSnapshot")]
public sealed record PlayerSnapshot(
    [property: OmniBufField(1, Name = "entity_id")] uint EntityId,
    [property: OmniBufField(2, Name = "position")] OmniVector3 Position,
    [property: OmniBufField(3, Name = "rotation")] OmniQuaternion Rotation,
    [property: OmniBufField(4, Name = "tint")] OmniColor Tint);

var snapshot = new PlayerSnapshot(
    42u,
    OmniVector3.FromGodot(player.GlobalPosition),
    OmniQuaternion.FromGodot(player.Quaternion),
    OmniColor.FromGodot(Colors.Orange));

byte[] wire = OmniBufSerializer.Marshal(snapshot);
```
