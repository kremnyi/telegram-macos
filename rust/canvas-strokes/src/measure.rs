use crate::manipulation::{
    Placement, Resize, magnified, minimum_side, moved, resized, tail, turned,
};
use crate::viewport::{Viewport, entity_line_width, marker_brush_alpha, stroke_width, unit};
use crate::{CanvasTransform, mid_point, normalized_mid};

fn placement(v: &[f64; 7]) -> Placement {
    Placement {
        origin: [v[0], v[1]],
        view_scale: v[2],
        position: [v[3], v[4]],
        rotation: v[5],
        scale: v[6],
    }
}

fn viewport(v: &[f64; 7]) -> Viewport {
    Viewport {
        size: [v[0], v[1]],
        image: [v[2], v[3]],
        zoom: v[4],
        offset: [v[5], v[6]],
    }
}

fn shown(view: &Viewport) -> Vec<f64> {
    let ([x, y], [width, height]) = view.frame();
    let [middle_x, middle_y] = view.size.map(|side| side / 2.0);
    vec![
        view.zoom,
        view.offset[0],
        view.offset[1],
        x,
        y,
        width,
        height,
        view.scale(),
        middle_x,
        middle_y,
    ]
}

pub fn measure(operation: u64, input: &[f64]) -> Option<Vec<f64>> {
    let yes = |value: bool| f64::from(u8::from(value));
    Some(match (operation, input) {
        (0, [width, height, angle, flipped, points @ ..]) => {
            let turn = CanvasTransform::new(*width, *height, *angle, *flipped != 0.0);
            let (points, []) = points.as_chunks::<2>() else {
                return None;
            };
            let mut out = vec![turn.width, turn.height, turn.radians];
            out.extend(points.iter().flat_map(|point| turn.apply(*point)));
            out
        }
        (1, &[a, b, c, d, e, f]) => mid_point([a, b], [c, d], [e, f]).to_vec(),
        (2, &[a, b, c, d, e, f]) => normalized_mid([a, b], [c, d], [e, f]).to_vec(),
        (3, [place @ .., width, height, inset]) => placement(place.try_into().ok()?)
            .edge_handles([*width, *height], *inset)
            .concat(),
        (4, [place @ .., width, height]) => placement(place.try_into().ok()?)
            .resize_handles([*width, *height])
            .iter()
            .flat_map(|(_, point)| *point)
            .collect(),
        (5, [place @ .., width, height, x, y, mirrored]) => placement(place.try_into().ok()?)
            .tail_handle([*width, *height], [*x, *y], *mirrored != 0.0)
            .to_vec(),
        (6, [place @ .., width, height, inset]) => placement(place.try_into().ok()?)
            .outline([*width, *height], *inset)
            .to_vec(),
        (7, &[x, y, dx, dy, width, height, view_width, scale]) => {
            let found = moved([x, y], [dx, dy], [width, height], view_width, scale);
            let [x, y] = found.position;
            vec![x, y, yes(found.snaps_x), yes(found.snaps_y)]
        }
        (8, &[scale, rotation, a, b, c, d, e, f]) => {
            let found = turned(scale, rotation, [a, b], [c, d], [e, f]);
            vec![found.scale, found.rotation, yes(found.snaps)]
        }
        (9, &[width, height, x, y, dx, dy, scale, rotation, minimum, keeps]) => {
            let resize = Resize {
                handle: [x, y].map(|side| if side < 0.0 { -1 } else { i8::from(side > 0.0) }),
                delta: [dx, dy],
                scale,
                rotation,
                minimum,
                keeps_aspect: keeps != 0.0,
            };
            let (size, shift) = resized([width, height], resize);
            [size, shift].concat()
        }
        (10, &[width, height, factor, minimum]) => {
            magnified([width, height], factor, minimum).to_vec()
        }
        (11, &[width, height]) => vec![minimum_side([width, height])],
        (12, &[x, y, width, height]) => tail([x, y], [width, height]).to_vec(),
        (13, view) => shown(&viewport(view.try_into().ok()?)),
        (14, [view @ .., zoom, x, y]) => {
            let mut view = viewport(view.try_into().ok()?);
            view.set_zoom(*zoom, [*x, *y]);
            shown(&view)
        }
        (15, [view @ .., dx, dy]) => {
            let mut view = viewport(view.try_into().ok()?);
            view.scroll([*dx, *dy]);
            shown(&view)
        }
        (16, &[marker, normalized, width, height]) => {
            vec![stroke_width(marker != 0.0, normalized, [width, height])]
        }
        (17, &[normalized, width, height]) => vec![entity_line_width(normalized, [width, height])],
        (18, &[alpha, weight]) => vec![marker_brush_alpha(alpha, weight)],
        (19, &[width, height]) => vec![unit([width, height])],
        (20, [place @ .., x, y]) => placement(place.try_into().ok()?).canvas([*x, *y]).to_vec(),
        (21, [view @ .., x, y]) => viewport(view.try_into().ok()?).canvas([*x, *y]).to_vec(),
        (22, [view @ .., x, y]) => viewport(view.try_into().ok()?).reference([*x, *y]).to_vec(),
        _ => return None,
    })
}
