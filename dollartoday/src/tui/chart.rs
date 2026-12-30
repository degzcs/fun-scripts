const BLOCKS: [char; 8] = ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'];

pub fn braille(values: &[f64], width: usize, height: usize) -> Vec<String> {
    if values.is_empty() || width == 0 || height == 0 {
        return vec![" ".repeat(width); height];
    }

    let pixel_width = width * 2;
    let pixel_height = height * 4;
    let (min, max) = values
        .iter()
        .fold((f64::INFINITY, f64::NEG_INFINITY), |(min, max), value| {
            (min.min(*value), max.max(*value))
        });
    let mut grid = vec![vec![0u8; width]; height];

    let points: Vec<(usize, usize)> = values
        .iter()
        .enumerate()
        .map(|(index, value)| {
            let x = if values.len() == 1 {
                pixel_width - 1
            } else {
                ((index * (pixel_width - 1)) as f64 / (values.len() - 1) as f64).round() as usize
            };
            let y = if max == min {
                pixel_height / 2
            } else {
                (((value - min) / (max - min)) * (pixel_height - 1) as f64).round() as usize
            };
            (x, pixel_height - 1 - y)
        })
        .collect();

    for pair in points.windows(2) {
        draw_line(&mut grid, pair[0], pair[1], width, height);
    }
    for point in &points {
        set_pixel(&mut grid, point.0, point.1, width, height);
    }

    grid.iter()
        .map(|row| {
            row.iter()
                .map(|bits| char::from_u32(0x2800 + *bits as u32).unwrap_or(' '))
                .collect()
        })
        .collect()
}

pub fn sparkline(values: &[f64], width: Option<usize>) -> String {
    if values.is_empty() {
        return String::new();
    }
    let values = match width {
        Some(width) if values.len() > width => &values[values.len() - width..],
        _ => values,
    };
    let (min, max) = values
        .iter()
        .fold((f64::INFINITY, f64::NEG_INFINITY), |(min, max), value| {
            (min.min(*value), max.max(*value))
        });
    values
        .iter()
        .map(|value| {
            let level = if max == min {
                3
            } else {
                (((value - min) / (max - min)) * (BLOCKS.len() - 1) as f64).round() as usize
            };
            BLOCKS[level.min(BLOCKS.len() - 1)]
        })
        .collect()
}

fn braille_bits(row: usize, col: usize) -> u8 {
    let table = [[0x01, 0x08], [0x02, 0x10], [0x04, 0x20], [0x40, 0x80]];
    table[row][col]
}

fn draw_line(
    grid: &mut [Vec<u8>],
    from: (usize, usize),
    to: (usize, usize),
    width: usize,
    height: usize,
) {
    let (x0, y0) = (from.0 as isize, from.1 as isize);
    let (x1, y1) = (to.0 as isize, to.1 as isize);
    let dx = (x1 - x0).abs();
    let dy = -(y1 - y0).abs();
    let sx = if x0 < x1 { 1 } else { -1 };
    let sy = if y0 < y1 { 1 } else { -1 };
    let mut err = dx + dy;
    let mut x = x0;
    let mut y = y0;
    loop {
        set_pixel_checked(grid, x, y, width, height);
        if x == x1 && y == y1 {
            break;
        }
        let e2 = 2 * err;
        if e2 >= dy {
            err += dy;
            x += sx;
        }
        if e2 <= dx {
            err += dx;
            y += sy;
        }
    }
}

fn set_pixel(map: &mut [Vec<u8>], x: usize, y: usize, width: usize, height: usize) {
    let col = x / 2;
    let row = y / 4;
    if col >= width || row >= height {
        return;
    }
    map[row][col] |= braille_bits(y % 4, x % 2);
}

fn set_pixel_checked(map: &mut [Vec<u8>], x: isize, y: isize, width: usize, height: usize) {
    if x < 0 || y < 0 {
        return;
    }
    set_pixel(map, x as usize, y as usize, width, height);
}
