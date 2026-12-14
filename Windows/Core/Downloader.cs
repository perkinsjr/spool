using System.Buffers;
using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;

namespace Spool;

public record CopyProgress(long Received, long Total, long Speed);

public sealed class Downloader(Network network)
{
    private static void Validate(HttpResponseMessage response)
    {
        if (response.StatusCode is not (HttpStatusCode.OK or HttpStatusCode.PartialContent))
            throw new UserError($"The server declined the file request (HTTP {(int)response.StatusCode}). Retry to get a fresh link.");
        var headers = response.Content.Headers;
        if (headers.ContentType?.MediaType?.ToLowerInvariant() is "text/html" or "application/json" or "application/problem+json" or "application/xhtml+xml")
            throw new UserError("The server sent a page instead of a media file.");
        if (headers.ContentEncoding.Any(s => !s.Equals("identity",StringComparison.OrdinalIgnoreCase)))
            throw new UserError("The server encoded the file unexpectedly. Try another source.");
    }
    private static void CheckSize(long total, long expected)
    {
        if (expected > 0 && total > 0 && total != expected)
            throw new UserError("The file size differs from the source. Refresh Downloads and check the selected file.");
    }
    public async Task Check(Uri uri, long expected, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(40));
        using var result = await network.Get(uri,Links.TorBox,timeout.Token,new(0,0)).ConfigureAwait(false);
        Validate(result);
        long? size = result.Content.Headers.ContentLength;
        if (result.StatusCode == HttpStatusCode.PartialContent)
        {
            var range = result.Content.Headers.ContentRange;
            if (range is not { Unit:"bytes", From:0, To:0 } || size is not (null or 1)) throw new UserError("The server didn’t confirm the requested byte range.");
            size = range.Length;
        }
        if (size is not > 0) throw new UserError("The server didn’t confirm the file size.");
        CheckSize(size.Value,expected);
    }

    public async Task<string> Save(Uri uri, Transfer job, IProgress<CopyProgress>? progress, CancellationToken ct)
    {
        if (!Media.Video(job.Filename) && !Media.Subtitle(job.Filename)) throw new UserError("Choose a video or subtitle file.");
        bool cloud = job.Origin != null;
        if (!(cloud ? Links.TorBox(uri) : Links.PublicVideo(uri))) throw new UserError("Spool blocked an unrecognized file server.");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var token = timeout.Token;
        timeout.CancelAfter(TimeSpan.FromSeconds(90));
        Directory.CreateDirectory(job.Folder);
        var temp = job.Partial;
        if (File.Exists(temp) && (File.GetAttributes(temp) & FileAttributes.ReparsePoint) != 0)
            throw new UserError("The partial file is a link. Select a different download folder.");
        await using (var file = new FileStream(temp,FileMode.OpenOrCreate,FileAccess.Write,FileShare.Read,65536,
            FileOptions.Asynchronous | FileOptions.SequentialScan))
        {
            long start = file.Length;
            if (job.Size > 0 && start > job.Size) start = 0;
            using var response = await network.Get(uri,cloud ? Links.TorBox : Links.PublicHost,token,
                start > 0 ? new RangeHeaderValue(start,null) : null).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable)
            {
                file.SetLength(0);
                throw new UserError("The partial file no longer matches the source. Retry to start over.");
            }
            Validate(response);
            var headers = response.Content.Headers;
            long total = headers.ContentLength ?? 0;
            if (response.StatusCode == HttpStatusCode.PartialContent)
            {
                var range = headers.ContentRange;
                if (range is not { Unit:"bytes", Length: > 0 } || range.From != start || range.Length <= start ||
                    range.To != range.Length - 1 || (total > 0 && total != range.Length - start))
                {
                    file.SetLength(0);
                    throw new UserError("The server returned a different byte range. Retry to start over.");
                }
                total = range.Length.Value;
            }
            else start = 0; // Range ignored. Restart only after checking the new response.
            CheckSize(total,job.Size);
            if (total == 0) total = job.Size;
            if (start == 0) file.SetLength(0);
            file.Position = start;
            await using var body = await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
            var buffer = ArrayPool<byte>.Shared.Rent(128*1024);
            var clock = Stopwatch.StartNew();
            long received = start, last = start;
            try
            {
                progress?.Report(new(start,total,0));
                int n;
                while ((n = await body.ReadAsync(buffer.AsMemory(),token).ConfigureAwait(false)) > 0)
                {
                    if (total > 0 && received > total - n) throw new UserError("The file exceeded its advertised size. Try another source.");
                    await file.WriteAsync(buffer.AsMemory(0,n),token).ConfigureAwait(false);
                    received += n;
                    timeout.CancelAfter(TimeSpan.FromSeconds(90));
                    if (clock.ElapsedMilliseconds >= 400)
                    {
                        progress?.Report(new(received,total,(long)((received-last)/clock.Elapsed.TotalSeconds)));
                        last = received;
                        clock.Restart();
                    }
                }
                if (received <= 0 || (total > 0 && received != total))
                    throw new UserError("The transfer stopped early. Retry to resume the partial file.");
                await file.FlushAsync(token).ConfigureAwait(false);
                progress?.Report(new(received,received,0));
            }
            finally { ArrayPool<byte>.Shared.Return(buffer); }
        }
        token.ThrowIfCancellationRequested();
        var filename = Media.Clean(job.Filename);
        string stem = Path.GetFileNameWithoutExtension(filename), extension = Path.GetExtension(filename);
        for (int n = 1; n <= 10000; n++)
        {
            string output = Path.Combine(job.Folder, n == 1 ? filename : $"{stem} ({n}){extension}");
            try { File.Move(temp,output,overwrite:false); return output; }
            catch (IOException) when (File.Exists(output) || Directory.Exists(output)) { }
        }
        throw new UserError("Too many files have this name. Choose another download folder.");
    }
}
