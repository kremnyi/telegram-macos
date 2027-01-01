use loom_bridge::border;
use telegram_map_camera::{Camera, Coordinate, Point, Size};

border! {
    fill telegram_map_camera = fill_answer;
}

const TILE_WORDS: usize = 4;

fn place(coordinate: Option<Coordinate>) -> [f64; 3] {
    coordinate.map_or([f64::NAN; 3], |c| [c.latitude(), c.longitude(), 0.0])
}

fn words(camera: Camera) -> [f64; 3] {
    [camera.x, camera.y, camera.zoom]
}

fn write(output: &mut [[u8; 8]], values: &[f64]) {
    for (slot, value) in output.iter_mut().zip(values) {
        *slot = value.to_ne_bytes();
    }
}

fn fill_tiles(camera: Camera, size: Size, output: &mut [[u8; 8]]) {
    let mut tiles = camera.tiles(size);
    tiles.retain(|tile| tile.origin.y < size.height);
    let (zoom, length) = tiles.first().map_or((0.0, 0.0), |tile| (tile.zoom as f64, tile.length));
    let (head, rest) = output.split_at_mut(3);
    write(head, &[tiles.len() as f64, zoom, length]);
    for (slot, tile) in rest.chunks_exact_mut(TILE_WORDS).zip(&tiles) {
        write(slot, &[tile.x as f64, tile.y as f64, tile.origin.x, tile.origin.y]);
    }
}

pub fn fill_answer(question: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (input, []) = input.as_chunks::<8>() else {
        return false;
    };
    let (output, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let Ok(input) = <&[[u8; 8]; 9]>::try_from(input) else {
        return false;
    };
    if output.len() < 3 {
        return false;
    }
    let [x, y, zoom, width, height, a, b, c, d] = input.map(f64::from_ne_bytes);
    let (camera, size, point) = (Camera { x, y, zoom }, Size { width, height }, Point { x: a, y: b });
    let answer = match question {
        0 => Coordinate::new(a, b).map_or([f64::NAN; 3], |center| words(Camera::around(center, c, size))),
        1 => place(camera.center()),
        2 => place(camera.coordinate(point, size)),
        3 => Coordinate::new(a, b).map_or([f64::NAN; 3], |place| {
            let shown = camera.point(place, size);
            [shown.x, shown.y, 0.0]
        }),
        4 => words(camera.moved(point, size)),
        5 => words(camera.zoomed(c, point, size)),
        6 => words(camera.kept(size)),
        7 => words(camera.between(&Camera { x: a, y: b, zoom: c }, d)),
        8 => {
            fill_tiles(camera, size, output);
            return true;
        }
        _ => return false,
    };
    write(output, &answer);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ask(question: u64, input: [f64; 9], count: usize) -> Option<Vec<f64>> {
        let input = input.map(f64::to_ne_bytes);
        let mut output = vec![0; count * 8];
        fill_answer(question, input.as_flattened(), &mut output)
            .then(|| output.as_chunks::<8>().0.iter().map(|word| f64::from_ne_bytes(*word)).collect())
    }

    #[test]
    fn answers_are_those_of_the_crate() {
        let size = Size { width: 800.0, height: 600.0 };
        let dubai = Coordinate::new(25.2, 55.27).unwrap();
        let camera = Camera::around(dubai, 0.5, size);
        let with = |rest: [f64; 4]| {
            let [a, b, c, d] = rest;
            [camera.x, camera.y, camera.zoom, 800.0, 600.0, a, b, c, d]
        };
        let point = Point { x: 13.0, y: 640.0 };
        let target = Camera { x: 0.9, y: 0.2, zoom: 4.0 };
        let shown = camera.point(dubai, size);
        let none = [0.0; 4];
        for (question, rest, expected) in [
            (0, [25.2, 55.27, 0.5, 0.0], words(camera)),
            (1, none, place(camera.center())),
            (2, [13.0, 640.0, 0.0, 0.0], place(camera.coordinate(point, size))),
            (3, [25.2, 55.27, 0.0, 0.0], [shown.x, shown.y, 0.0]),
            (4, [13.0, 640.0, 0.0, 0.0], words(camera.moved(point, size))),
            (5, [13.0, 640.0, 1.5, 0.0], words(camera.zoomed(1.5, point, size))),
            (6, none, words(camera.kept(size))),
            (7, [0.9, 0.2, 4.0, 0.3], words(camera.between(&target, 0.3))),
        ] {
            assert_eq!(ask(question, with(rest), 3).unwrap(), expected, "question {question}");
        }
        assert!(ask(0, with([91.0, 0.0, 1.0, 0.0]), 3).unwrap()[0].is_nan());
    }

    #[test]
    fn tiles_say_their_number_also_when_they_do_not_fit() {
        let camera = Camera { x: 0.5, y: 0.5, zoom: 3.0 };
        let size = Size { width: 900.0, height: 700.0 };
        let tiles = camera.tiles(size);
        let input = [0.5, 0.5, 3.0, 900.0, 700.0, 0.0, 0.0, 0.0, 0.0];
        let whole = ask(8, input, 3 + tiles.len() * TILE_WORDS).unwrap();
        assert_eq!(whole[..3], [tiles.len() as f64, 3.0, tiles[0].length]);
        for (words, tile) in whole[3..].chunks_exact(TILE_WORDS).zip(&tiles) {
            assert_eq!(words, [tile.x as f64, tile.y as f64, tile.origin.x, tile.origin.y]);
        }
        assert_eq!(ask(8, input, 3 + TILE_WORDS).unwrap(), whole[..3 + TILE_WORDS]);
        assert_eq!(ask(8, [0.0; 9], 3).unwrap(), [0.0; 3]);
    }

    #[test]
    fn a_view_outside_the_world_has_no_tiles() {
        let view = |y| ask(8, [0.5, y, 0.0, 100.0, 100.0, 0.0, 0.0, 0.0, 0.0], 3).unwrap();
        assert_eq!(view(-1.0), [0.0; 3]);
        assert_eq!(view(2.0), [0.0; 3]);
        assert_eq!(view(0.0)[0], 1.0);
    }

    #[test]
    fn a_wrong_message_is_refused() {
        assert!(ask(9, [0.0; 9], 3).is_none());
        assert!(ask(1, [0.0; 9], 2).is_none());
        assert!(!fill_answer(1, &[0; 71], &mut [0; 24]));
        assert!(!fill_answer(1, &[0; 64], &mut [0; 24]));
        assert!(!fill_answer(1, &[0; 72], &mut [0; 25]));
    }
}
