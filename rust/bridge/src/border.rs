#![allow(unsafe_code)]

use crate::{DONE, FAILED, REFUSED, gift};
use std::{
    mem::forget,
    panic::{AssertUnwindSafe, catch_unwind},
    slice,
};

trait Number: Copy {}

macro_rules! numbers {
    ($($number:ty)*) => { $(impl Number for $number {})* };
}

numbers!(u8 u16 u32 u64 i8 i16 i32 i64 f32 f64);

fn guard<R>(failed: R, work: impl FnOnce() -> R) -> R {
    catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|payload| {
        forget(payload);
        failed
    })
}

fn is_whole<T>(data: *const T, length: usize) -> bool {
    !data.is_null() && data.is_aligned() && length <= isize::MAX as usize / size_of::<T>()
}

fn lend<T: Number, R>(data: *const T, length: usize, work: impl FnOnce(Option<&[T]>) -> R) -> R {
    if length == 0 {
        work((!data.is_null()).then_some(&[]))
    } else {
        work(is_whole(data, length).then(|| unsafe { slice::from_raw_parts(data, length) }))
    }
}

fn lend_mut<T: Number, R>(
    data: *mut T,
    length: usize,
    work: impl FnOnce(Option<&mut [T]>) -> R,
) -> R {
    if length == 0 {
        work((!data.is_null()).then_some(&mut []))
    } else {
        work(is_whole(data, length).then(|| unsafe {
            data.write_bytes(0, length);
            slice::from_raw_parts_mut(data, length)
        }))
    }
}

fn overlaps<I, O>(input: *const I, count: usize, output: *mut O, length: usize) -> bool {
    let end = |start: usize, count: usize, size| start.saturating_add(count.saturating_mul(size));
    let ends =
        end(input.addr(), count, size_of::<I>()).min(end(output.addr(), length, size_of::<O>()));
    input.addr().max(output.addr()) < ends
}

fn fill_from_two<I: Number, J: Number, O: Number>(
    (first, count): (*const I, usize),
    (second, second_count): (*const J, usize),
    (output, length): (*mut O, usize),
    work: impl FnOnce(&[I], &[J], &mut [O]) -> bool,
) -> u32 {
    guard(FAILED, || {
        if overlaps(first, count, output, length) || overlaps(second, second_count, output, length)
        {
            return REFUSED;
        }
        lend(first, count, |first| {
            lend(second, second_count, |second| {
                let Some((first, second)) = first.zip(second) else {
                    return REFUSED;
                };
                lend_mut(output, length, |output| {
                    let is_done = output.is_some_and(|output| work(first, second, output));
                    if is_done { DONE } else { REFUSED }
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn telegram_gift_background(
    numbers: *const f64,
    count: usize,
    alpha: *const u8,
    alpha_length: usize,
    glyph_width: u32,
    glyph_height: u32,
    bgra: *mut u8,
    length: usize,
) -> u32 {
    fill_from_two(
        (numbers, count),
        (alpha, alpha_length),
        (bgra, length),
        |numbers, alpha, bgra| {
            gift::draw(numbers, alpha, [glyph_width, glyph_height], bgra).is_some()
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        panic::panic_any,
        ptr::{null, null_mut},
    };

    fn add(words: &[u16], numbers: &[u32], output: &mut [u32]) -> bool {
        output[0] += u32::from(words[1]) + numbers[1];
        true
    }

    #[test]
    fn each_input_and_the_buffer_are_checked() {
        let (words, numbers, mut output) = ([1u16, 2], [3u32, 4], [5u32, 6, 7]);
        let (first, second) = ((words.as_ptr(), 2), (numbers.as_ptr(), 2));
        let place = output.as_mut_ptr();
        for first in [
            (null(), 0),
            (first.0.wrapping_byte_add(1), 1),
            (first.0, usize::MAX),
        ] {
            assert_eq!(fill_from_two(first, second, (place, 2), add), REFUSED);
        }
        for second in [
            (null(), 2),
            (second.0.wrapping_byte_add(2), 1),
            (second.0, usize::MAX),
        ] {
            assert_eq!(fill_from_two(first, second, (place, 2), add), REFUSED);
        }
        for output in [
            (null_mut(), 2),
            (place.wrapping_byte_add(1), 1),
            (place, usize::MAX),
        ] {
            assert_eq!(fill_from_two(first, second, output, add), REFUSED);
        }
        let own = place.wrapping_add(1).cast_const();
        assert_eq!(fill_from_two(first, (own, 2), (place, 2), add), REFUSED);
        assert_eq!(
            fill_from_two((own.cast(), 2), second, (place, 2), add),
            REFUSED
        );
        assert_eq!(output, [5, 6, 7]);
        assert_eq!(
            fill_from_two(first, second, (output.as_mut_ptr(), 2), add),
            DONE
        );
        assert_eq!(output, [6, 0, 7]);
    }

    #[test]
    fn a_buffer_that_was_never_written_is_filled_before_the_call() {
        let (words, numbers) = ([1u16, 2], [3u32, 4]);
        let mut output = Box::<[u32; 4]>::new_uninit();
        let place = (output.as_mut_ptr().cast(), 4);
        let state = fill_from_two((words.as_ptr(), 2), (numbers.as_ptr(), 2), place, add);
        assert_eq!(
            (state, *unsafe { output.assume_init() }),
            (DONE, [6, 0, 0, 0])
        );
    }

    #[test]
    fn a_panic_becomes_an_error() {
        struct Fragile;
        impl Drop for Fragile {
            fn drop(&mut self) {
                panic!("a panic on purpose");
            }
        }
        assert_eq!(guard(FAILED, || panic_any(Fragile)), FAILED);
        let (words, numbers, mut output) = ([1u16], [3u32], [5u32; 2]);
        let place = (output.as_mut_ptr(), 2);
        let state = fill_from_two((words.as_ptr(), 1), (numbers.as_ptr(), 1), place, add);
        assert_eq!(state, FAILED);
    }

    #[test]
    fn a_gift_is_drawn_into_the_buffer_of_the_caller() {
        let numbers = [4.0, 1.0, 1.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.2];
        let (alpha, mut bgra) = ([], [7; 64]);
        let mut draw = |count, length| {
            let bgra = bgra.as_mut_ptr();
            telegram_gift_background(
                numbers.as_ptr(),
                count,
                alpha.as_ptr(),
                0,
                0,
                0,
                bgra,
                length,
            )
        };
        assert_eq!(draw(9, 64), REFUSED);
        assert_eq!(draw(10, 63), REFUSED);
        assert_eq!(draw(10, 64), DONE);
        assert_eq!(bgra[..16], [51, 0, 255, 255].repeat(4));
        assert_eq!(bgra[16..], [0; 48]);
    }
}
