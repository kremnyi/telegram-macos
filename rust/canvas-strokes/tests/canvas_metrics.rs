#![forbid(unsafe_code)]

use std::f64::consts::{FRAC_PI_2, PI};
use telegram_canvas_strokes::manipulation::{
    Placement, Resize, magnified, minimum_side, moved, resized, tail, turned,
};
use telegram_canvas_strokes::viewport::{
    Viewport, entity_line_width, marker_brush_alpha, stroke_width, unit,
};
use telegram_canvas_strokes::{
    CanvasTransform, Point, arrow_head, marker_stamps, mid_point, normalized_mid,
};

fn close(a: f64, b: f64) {
    assert!((a - b).abs() <= 1e-9, "{a} {b}");
}

fn check(a: Point, b: Point) {
    close(a[0], b[0]);
    close(a[1], b[1]);
}

fn length(a: Point, b: Point) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

#[test]
fn rotation_and_flip_canvas_transform() {
    let identity = CanvasTransform::new(200.0, 100.0, 0.0, false);
    check([identity.width, identity.height], [200.0, 100.0]);
    close(identity.radians, 0.0);
    check(identity.apply([40.0, 25.0]), [40.0, 25.0]);
    let rotated = CanvasTransform::new(200.0, 100.0, 90.0, false);
    check([rotated.width, rotated.height], [100.0, 200.0]);
    check(rotated.apply([0.0, 0.0]), [100.0, 0.0]);
    let flipped = CanvasTransform::new(200.0, 100.0, 0.0, true);
    check(flipped.apply([40.0, 25.0]), [160.0, 25.0]);
}

#[test]
fn vector_mid_point_round_trip_both_sides() {
    let (start, end) = ([10.0, 20.0], [110.0, 20.0]);
    let positive = mid_point(start, end, [0.5, 0.25]);
    check(positive, [60.0, 45.0]);
    check(normalized_mid(start, end, positive), [0.5, 0.25]);
    let negative = mid_point(start, end, [0.3, -0.2]);
    check(negative, [40.0, 0.0]);
    check(normalized_mid(start, end, negative), [0.3, -0.2]);
}

#[test]
fn degenerate_vector_uses_safe_minimum_distance() {
    check(
        normalized_mid([5.0, 5.0], [5.0, 5.0], [5.0, 5.0]),
        [0.0, 0.0],
    );
}

#[test]
fn arrow_head_geometry_and_edge_cases() {
    assert!(arrow_head(&[], 2.0, 100.0, 100.0).is_none());
    assert!(arrow_head(&[[0.0, 0.0], [50.0, 0.0]], 2.0, 100.0, 100.0).is_none());
    assert!(arrow_head(&[[5.0, 5.0]; 3], 2.0, 100.0, 100.0).is_none());
    let tiny = [[0.0, 0.0], [2.0, 0.0], [4.0, 0.0]];
    assert!(arrow_head(&tiny, 2.0, 100.0, 100.0).is_none());

    let line = [[0.0, 0.0], [50.0, 0.0], [100.0, 0.0]];
    let basic = arrow_head(&line, 2.0, 200.0, 100.0).unwrap();
    check(basic[1], [100.0, 0.0]);
    close(length(basic[0], basic[1]), 10.0);
    close(length(basic[2], basic[1]), 10.0);
    let wing = |angle: f64| [100.0 + 10.0 * angle.cos(), 10.0 * angle.sin()];
    check(basic[0], wing(PI - 0.45));
    check(basic[2], wing(PI + 0.45));

    let long = [[0.0, 0.0], [100.0, 0.0], [200.0, 0.0]];
    let scaled = arrow_head(&long, 2.0, 1000.0, 500.0).unwrap();
    close(length(scaled[0], scaled[1]), 20.0);
    let thick = arrow_head(&long, 12.0, 500.0, 500.0).unwrap();
    close(length(thick[0], thick[1]), 36.0);
}

#[test]
fn a_thick_arrow_on_a_large_photo_keeps_its_head() {
    let stroke: Vec<Point> = (0..=100).map(|x| [22.0 * f64::from(x), 0.0]).collect();
    let head = arrow_head(&stroke, 320.0, 4032.0, 3024.0).unwrap();
    close(length(head[0], head[1]), 960.0);
    close(head[0][0], 2200.0 - 960.0 * 0.45_f64.cos());
}

#[test]
fn marker_stamps_spacing_and_brush_alpha_clamping() {
    assert!(marker_stamps(&[], 16.0).is_empty());
    let line = [[0.0, 0.0], [10.0, 0.0], [20.0, 0.0]];
    let fine = marker_stamps(&line, 8.0);
    let coarse = marker_stamps(&line, 160.0);
    assert!(fine.len() > coarse.len());
    close(coarse[0][0], 0.0);
    for pair in coarse.windows(2) {
        assert!(length(pair[0], pair[1]) >= 10.0 - 1e-9);
    }
    for pair in fine.windows(2) {
        assert!(length(pair[0], pair[1]) >= 1.0 - 1e-9);
    }
    close(marker_brush_alpha(0.5, 1.0), 1.0);
    close(marker_brush_alpha(0.1, 16.0), 0.1 / 16.0 * 5.5);
    close(marker_brush_alpha(0.8, 320.0), 0.275);
    close(marker_brush_alpha(0.1, 4.0), 0.1375);
}

#[test]
fn marker_and_pen_widths_across_normalized_range() {
    for (marker, normalized, width) in [
        (true, 0.0, 19.2),
        (true, 0.5, 96.0),
        (true, 1.0, 172.8),
        (false, 0.0, 3.84),
        (false, 0.5, 69.12),
        (false, 1.0, 134.4),
    ] {
        close(stroke_width(marker, normalized, [1920.0, 1080.0]), width);
    }
}

#[test]
fn tiny_canvas_keeps_minimum_widths() {
    for (marker, widths) in [(true, [10.0, 15.0, 20.0]), (false, [1.0, 5.5, 10.0])] {
        for (normalized, width) in [0.0, 0.5, 1.0].into_iter().zip(widths) {
            assert_eq!(stroke_width(marker, normalized, [100.0, 50.0]), width);
        }
    }
    assert_eq!(stroke_width(false, 0.0, [0.0, 0.0]), 1.0);
    assert_eq!(entity_line_width(0.5, [100.0, 50.0]), 10.0);
    assert_eq!(unit([0.0, 0.0]), 0.0);
}

#[test]
fn entity_line_width_and_unit_at_1920() {
    assert_eq!(unit([1920.0, 1080.0]), 1.0);
    assert_eq!(unit([960.0, 540.0]), 0.5);
    for (normalized, width) in [(0.0, 19.2), (0.5, 57.6), (1.0, 96.0)] {
        close(entity_line_width(normalized, [1920.0, 1080.0]), width);
    }
}

#[test]
fn swapped_axes_use_the_longer_side() {
    for marker in [true, false] {
        for normalized in [0.0, 0.25, 0.5, 1.0] {
            assert_eq!(
                stroke_width(marker, normalized, [1080.0, 1920.0]),
                stroke_width(marker, normalized, [1920.0, 1080.0])
            );
        }
    }
    assert_eq!(
        entity_line_width(0.3, [50.0, 3000.0]),
        entity_line_width(0.3, [3000.0, 50.0])
    );
    assert_eq!(unit([1080.0, 1920.0]), 1.0);
}

fn placement(rotation: f64, scale: f64) -> Placement {
    Placement {
        origin: [10.0, 20.0],
        view_scale: 0.5,
        position: [100.0, 200.0],
        rotation,
        scale,
    }
}

#[test]
fn placement_scales_turns_and_moves_in_that_order() {
    check(placement(0.0, 1.0).canvas([100.0, 200.0]), [60.0, 120.0]);
    check(placement(0.0, 2.0).apply([10.0, 0.0]), [70.0, 120.0]);
    check(placement(FRAC_PI_2, 2.0).apply([10.0, 0.0]), [60.0, 130.0]);
}

#[test]
fn edge_handles_keep_their_inset_in_screen_points() {
    for scale in [0.5, 1.0, 4.0] {
        let [left, right] = placement(0.0, scale).edge_handles([40.0, 20.0], 15.0);
        check(left, [60.0 - 10.0 * scale - 15.0, 120.0]);
        check(right, [60.0 + 10.0 * scale + 15.0, 120.0]);
    }
    check(
        placement(0.0, 4.0).outline([40.0, 20.0], 15.0),
        [110.0, 70.0],
    );
}

#[test]
fn resize_handles_go_row_by_row_without_the_center() {
    let handles = placement(0.0, 1.0).resize_handles([40.0, 20.0]);
    assert_eq!(
        handles.map(|(handle, _)| handle[0]),
        [-1, 0, 1, -1, 1, -1, 0, 1]
    );
    assert_eq!(
        handles.map(|(handle, _)| handle[1]),
        [-1, -1, -1, 0, 0, 1, 1, 1]
    );
    check(handles[0].1, [50.0, 115.0]);
    check(handles[7].1, [70.0, 125.0]);
}

#[test]
fn tail_handle_starts_at_the_bottom_edge() {
    let size = [40.0, 20.0];
    let start = placement(0.0, 1.0);
    check(start.tail_handle(size, [0.25, 6.0], false), [55.0, 128.0]);
    check(start.tail_handle(size, [0.25, 6.0], true), [65.0, 128.0]);
    check(tail([-10.0, 16.0], size), [0.25, 6.0]);
    check(tail([-90.0, -3.0], size), [0.0, 0.0]);
    check(tail([90.0, 300.0], size), [1.0, 20.0]);
    check(tail([0.0, 0.0], [0.0, 0.0]), [0.0, 0.0]);
}

#[test]
fn move_snaps_each_axis_to_the_middle_on_its_own() {
    let view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    let shift = |offset| {
        moved(
            [400.0, 100.0],
            offset,
            view.image,
            view.size[0],
            view.scale(),
        )
    };
    let near = shift([81.0, 0.0]);
    check(near.position, [500.0, 100.0]);
    assert!(near.snaps_x && !near.snaps_y);
    let edge = shift([80.0, 385.0]);
    check(edge.position, [480.0, 500.0]);
    assert!(!edge.snaps_x && edge.snaps_y);
}

#[test]
fn turn_scales_by_distance_and_snaps_to_eighths_of_a_turn() {
    let (center, start) = ([50.0, 50.0], [60.0, 50.0]);
    let snapped = turned(1.0, 0.0, center, start, [50.5, 70.0]);
    assert!(snapped.snaps);
    close(snapped.rotation, FRAC_PI_2);
    assert!((snapped.scale - 2.0).abs() <= 1e-3);
    let free = turned(1.0, 0.2, center, start, start);
    assert!(!free.snaps);
    close(free.rotation, 0.2);
    close(turned(1.0, 0.0, center, start, center).scale, 0.05);
}

fn resize(handle: [i8; 2], delta: Point, keeps_aspect: bool) -> Resize {
    Resize {
        handle,
        delta,
        scale: 1.0,
        rotation: 0.0,
        minimum: 30.0,
        keeps_aspect,
    }
}

#[test]
fn resize_holds_the_opposite_corner_in_place() {
    for rotation in [0.0, 0.4, -2.1] {
        let old = Placement {
            origin: [0.0, 0.0],
            view_scale: 1.0,
            position: [300.0, 300.0],
            rotation,
            scale: 1.5,
        };
        let (size, shift) = resized(
            [100.0, 60.0],
            Resize {
                handle: [1, -1],
                delta: [23.0, 11.0],
                scale: 1.5,
                rotation,
                minimum: 5.0,
                keeps_aspect: false,
            },
        );
        let new = Placement {
            position: [old.position[0] + shift[0], old.position[1] + shift[1]],
            ..old
        };
        check(
            new.apply([-size[0] / 2.0, size[1] / 2.0]),
            old.apply([-50.0, 30.0]),
        );
    }
}

#[test]
fn resize_stops_at_the_minimum_and_leaves_the_other_side_alone() {
    let size = [100.0, 60.0];
    let (shrunk, shift) = resized(size, resize([1, 0], [-500.0, 40.0], false));
    check(shrunk, [30.0, 60.0]);
    check(shift, [-35.0, 0.0]);
    check(
        resized(size, resize([1, 1], [10.0, 80.0], true)).0,
        [140.0, 140.0],
    );
    check(
        resized(size, resize([0, 1], [10.0, 20.0], true)).0,
        [80.0, 80.0],
    );
    check(magnified(size, 0.4, 30.0), [40.0, 30.0]);
    close(minimum_side([800.0, 600.0]), 30.0);
}

#[test]
fn photo_shrinks_to_fit_and_never_grows() {
    let wide = Viewport::new([500.0, 500.0], [1000.0, 600.0]);
    check(wide.frame().1, [500.0, 300.0]);
    check(wide.frame().0, [0.0, 100.0]);
    close(wide.scale(), 0.5);
    let tall = Viewport::new([500.0, 400.0], [600.0, 1000.0]);
    check(tall.frame().1, [240.0, 400.0]);
    let small = Viewport::new([500.0, 400.0], [100.0, 80.0]);
    check(small.frame().1, [100.0, 80.0]);
    check(small.frame().0, [200.0, 160.0]);
    close(small.scale(), 1.0);
}

#[test]
fn empty_canvas_keeps_finite_geometry() {
    let empty = Viewport::new([0.0, 0.0], [800.0, 600.0]);
    assert!(empty.frame().0.iter().all(|value| value.is_finite()));
    assert!(empty.scale().is_finite() && empty.scale() > 0.0);
}

#[test]
fn reference_and_canvas_points_round_trip_at_every_zoom() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 600.0]);
    for zoom in [1.0, 1.7, 3.0] {
        view.set_zoom(zoom, [120.0, 210.0]);
        check(view.canvas(view.reference([77.0, 133.0])), [77.0, 133.0]);
    }
}

#[test]
fn zoom_keeps_the_point_under_the_anchor_and_stays_between_one_and_three() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    let anchor = [200.0, 300.0];
    let held = view.reference(anchor);
    view.set_zoom(2.0, anchor);
    check(view.reference(anchor), held);
    view.set_zoom(9.0, anchor);
    assert_eq!(view.zoom, 3.0);
    view.set_zoom(0.2, anchor);
    assert_eq!(view.zoom, 1.0);
    check(view.frame().0, [0.0, 0.0]);
}

#[test]
fn scroll_stops_at_the_photo_edges() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    view.set_zoom(2.0, [250.0, 250.0]);
    check(view.frame().0, [-250.0, -250.0]);
    for (delta, origin) in [
        ([40.0, -20.0], [-210.0, -270.0]),
        ([5000.0, -5000.0], [0.0, -500.0]),
        ([-10.0, 10.0], [-10.0, -490.0]),
    ] {
        view.scroll(delta);
        check(view.frame().0, origin);
    }
}

#[test]
fn an_axis_that_fits_stays_centered_while_the_other_scrolls() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 200.0]);
    view.set_zoom(2.0, [250.0, 250.0]);
    view.scroll([30.0, 30.0]);
    check(view.frame().0, [-220.0, 150.0]);
}
