use crate::Point;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    pub size: [f64; 2],
    pub image: [f64; 2],
    pub zoom: f64,
    pub offset: Point,
}

impl Viewport {
    pub fn new(size: [f64; 2], image: [f64; 2]) -> Self {
        Self {
            size,
            image,
            zoom: 1.0,
            offset: [0.0, 0.0],
        }
    }

    pub fn canvas(&self, [x, y]: Point) -> Point {
        let (origin, scale) = (self.frame().0, self.scale());
        [origin[0] + x * scale, origin[1] + y * scale]
    }

    pub fn reference(&self, [x, y]: Point) -> Point {
        let (origin, scale) = (self.frame().0, self.scale());
        [(x - origin[0]) / scale, (y - origin[1]) / scale]
    }

    fn fitted(&self) -> [f64; 2] {
        let limit = self.size.map(|side| larger(1.0, side));
        let mut result = self.image;
        if result[0] > limit[0] {
            result = [
                limit[0],
                (result[1] * limit[0] / larger(result[0], 1.0)).ceil(),
            ];
        }
        if result[1] > limit[1] {
            result = [
                (result[0] * limit[1] / larger(result[1], 1.0)).ceil(),
                limit[1],
            ];
        }
        result
    }

    fn scaled(&self) -> [f64; 2] {
        self.fitted().map(|side| side * self.zoom)
    }

    pub fn frame(&self) -> (Point, [f64; 2]) {
        let content = self.scaled();
        let origin = [0, 1].map(|axis| {
            let (side, content) = (self.size[axis], content[axis]);
            let centered = (side - content) / 2.0;
            if content > side {
                smaller(0.0, larger(side - content, centered + self.offset[axis]))
            } else {
                centered
            }
        });
        (origin, content)
    }

    pub fn scale(&self) -> f64 {
        self.scaled()[0] / larger(1.0, self.image[0])
    }

    pub fn set_zoom(&mut self, zoom: f64, anchor: Point) {
        let held = self.reference(anchor);
        self.zoom = larger(1.0, smaller(3.0, zoom));
        let (content, scale) = (self.scaled(), self.scale());
        self.offset = [0, 1].map(|axis| {
            anchor[axis] - held[axis] * scale - (self.size[axis] - content[axis]) / 2.0
        });
        self.clamp();
    }

    pub fn scroll(&mut self, [dx, dy]: Point) {
        self.offset = [self.offset[0] + dx, self.offset[1] + dy];
        self.clamp();
    }

    fn clamp(&mut self) {
        let (shown, content) = self.frame();
        self.offset = [0, 1].map(|axis| shown[axis] - (self.size[axis] - content[axis]) / 2.0);
    }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

pub fn stroke_width(marker: bool, normalized: f64, [width, height]: [f64; 2]) -> f64 {
    let long = larger(width, height);
    let [least, most] = if marker {
        [larger(10.0, long * 0.01), larger(20.0, long * 0.09)]
    } else {
        [larger(1.0, long * 0.002), larger(10.0, long * 0.07)]
    };
    least + (most - least) * normalized
}

pub fn entity_line_width(normalized: f64, [width, height]: [f64; 2]) -> f64 {
    let long = larger(width, height);
    let least = larger(10.0, long * 0.01);
    least + (larger(10.0, long * 0.05) - least) * normalized
}

pub fn marker_brush_alpha(alpha: f64, weight: f64) -> f64 {
    let step = larger(1.0, weight / 16.0);
    smaller(1.0, alpha / larger(1.0, weight / step) * 5.5)
}

pub fn unit([width, height]: [f64; 2]) -> f64 {
    larger(width, height) / 1920.0
}
