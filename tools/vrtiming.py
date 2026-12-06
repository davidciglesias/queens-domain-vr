"""Step 152: fpsVR-style frame-timing logger (SteamVR compositor timings of the running VR game).

Runs as a BACKGROUND OpenVR app (never the scene app, so it can't close the game).
Works on the fake headset (fps there is capped, but GPU ms per frame are real) and on the real headset.

  tools/fakevr/venv/Scripts/python tools/vrtiming.py [seconds=30] [tag] [--every 5]

Prints one summary line per --every seconds and a total line:
  app GPU ms (avg / p95), CPU frame interval, frames, dropped, reprojected, mispresented.
Appends the total line to backups/logs/vrtiming.csv.
"""
import ctypes, os, sys, time
import openvr


def main():
	args = [a for a in sys.argv[1:] if not a.startswith("--")]
	every = 5.0
	if "--every" in sys.argv:
		every = float(sys.argv[sys.argv.index("--every") + 1])
		args = [a for a in args if a != sys.argv[sys.argv.index("--every") + 1]]
	secs = float(args[0]) if len(args) > 0 else 30.0
	tag = args[1] if len(args) > 1 else "run"
	openvr.init(openvr.VRApplication_Background)
	comp = openvr.VRCompositor()
	fn = comp.function_table.getFrameTiming
	seen, win, tot = -1, [], []
	t0 = time.time()
	tw = t0
	try:
		while time.time() - t0 < secs:
			for ago in range(8, -1, -1):  # last frames, oldest first
				t = openvr.Compositor_FrameTiming()
				t.m_nSize = ctypes.sizeof(openvr.Compositor_FrameTiming)
				if not fn(ctypes.byref(t), ago):
					continue
				if t.m_nFrameIndex <= seen:
					continue
				seen = t.m_nFrameIndex
				row = (t.m_flPreSubmitGpuMs + t.m_flPostSubmitGpuMs, t.m_flClientFrameIntervalMs, t.m_nNumDroppedFrames,
					t.m_nReprojectionFlags, t.m_nNumMisPresented, t.m_flTotalRenderGpuMs)
				win.append(row)
				tot.append(row)
			if time.time() - tw >= every and win:
				print(fmt("  %5.1fs" % (time.time() - t0), win), flush=True)
				win, tw = [], time.time()
			time.sleep(0.02)
	finally:
		openvr.shutdown()
	line = fmt("TOTAL " + tag, tot)
	print(line, flush=True)
	out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "backups", "logs", "vrtiming.csv")
	with open(out, "a", encoding="utf-8") as f:
		f.write(time.strftime("%Y-%m-%d %H:%M:%S") + ", " + line + "\n")


def fmt(head, rows):
	if not rows:
		return head + ": no frames (is a VR game running?)"
	gpu = sorted(r[0] for r in rows)
	n = len(rows)
	iv = [r[1] for r in rows if r[1] > 0]
	return "%s: frames=%d appGPU avg=%.2f p95=%.2f max=%.2f ms | interval avg=%.1f ms (%.0f fps) | dropped=%d reproj=%d mispresent=%d" % (
		head, n, sum(gpu) / n, gpu[int(n * 0.95) - 1 if n > 1 else 0], gpu[-1],
		(sum(iv) / len(iv)) if iv else 0, (1000.0 * len(iv) / sum(iv)) if iv and sum(iv) > 0 else 0,
		sum(r[2] for r in rows), sum(1 for r in rows if r[3] != 0), sum(r[4] for r in rows))


if __name__ == "__main__":
	main()
