"""Verify the actual artwork and camera movement inside a decoded Forma take."""
from statistics import median


def opening(rows, fps=60):
    """The first real shape change is also visible in the short live tests."""
    assert len(rows) >= round(fps*1.72)
    sample = rows[round(.15*fps):round(.95*fps)]
    initial = median(r[2] for r in sample)
    zoom = median(r[2] for r in rows[round(1.67*fps):round(1.8*fps)])
    colors = median(r[3] for r in sample)
    distinct = len({r[6] for r in sample})
    assert 1150 < initial < 1330 and 900 < zoom < initial - 110, (initial, zoom)
    assert colors > 90 and distinct >= 12, (colors, distinct)
    return dict(initial_x=initial, zoom_x=zoom, red_probes=colors, distinct_artwork_hashes=distinct)


def measure(rows, fps=60):
    def series(start, end, column):
        return [r[column] for r in rows[round(start*fps):round(end*fps)]]
    assert len(rows) >= fps*9.5
    initial = median(series(.15, .95, 2))
    zoom = median(series(1.95, 2.45, 2))
    reset = median(series(3.43, 3.9, 2))
    red = median(series(.15, .95, 3))
    white = median(series(5.65, 6.1, 4))
    end_red = median(series(8.9, 9.5, 3))
    end_white = median(series(8.9, 9.5, 4))
    unique = len(set(series(.15, 1.15, 6)))
    # Probe continuously inside the selected window, not the red backdrop.
    assert 1150 < initial < 1330 and 900 < zoom < initial-110 and abs(initial-reset) < 12, (initial, zoom, reset)
    assert red > 90 and white > 65 and end_white > 100 and end_red < red*.25, (red, white, end_red, end_white)
    assert unique >= 12, f"Nearly static artwork: {unique} distinct sampled frames in the first second"
    a = series(1.3, 2.3, 2)
    assert all(x > 900 for x in series(1.3, 2.45, 2)), "Missing panel edge during zoom"
    deltas = [v-u for u, v in zip(a, a[1:])]
    assert deltas and max(map(abs, deltas)) < 35 and max(deltas) <= 3, deltas
    return dict(panel_initial_x=initial, panel_zoom_x=zoom, panel_reset_x=reset,
                max_zoom_step_px=max(map(abs, deltas)), max_reverse_step_px=max(0, max(deltas)),
                red_probes_before=red, white_probes_after=white, red_probes_end=end_red,
                white_probes_end=end_white, distinct_sample_hashes_first_second=unique)
