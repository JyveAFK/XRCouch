using System.Security.Cryptography;
using System.Text;

namespace XRCouch.Server.Data;

public static class ShareCodes
{
    /// <summary>The same letters the app uses: no I, O, 0 or 1, so codes are easy to read out.</summary>
    public const string Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    public const int Length = 5;

    public static string? Normalize(string? code)
    {
        if (code is null)
            return null;
        code = code.Trim().ToUpperInvariant();
        if (code.Length != Length || code.Any(c => !Alphabet.Contains(c)))
            return null;
        return code;
    }

    public static string NewCode() =>
        string.Create(Length, 0, (span, _) =>
        {
            for (var i = 0; i < span.Length; i++)
                span[i] = Alphabet[RandomNumberGenerator.GetInt32(Alphabet.Length)];
        });

    public static string HashKey(string key) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(key)));
}
