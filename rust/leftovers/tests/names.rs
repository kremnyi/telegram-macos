use telegram_leftovers::{answer, is_archive, is_temporary};

const ID: &str = "0B8E7C1A-5D3F-4A2B-9C6D-1234567890AF";

#[test]
fn every_name_the_application_gives_a_temporary_file_is_temporary() {
    for name in [
        "tg_image_4025337891.jpeg",
        "tg_image_7.gif",
        "tg_avatar_12345678901234567.jpg",
        "tg_preview_-5123_42.pdf",
        "tg_preview_5123_42.",
        "tg_preview_1_2.a\nb",
        "tg_preview_placeholder_17.png",
        "tg_preview_placeholder_a\u{301}.png",
        "edited_video_4025337891.mp4",
        "edited_video_stream_7.mp4",
        "ios_scan_4025337891.pdf",
        "subject_sticker_-4025337891.webp",
        "subject_sticker_7.webp",
        "tg_temp_archive_4000000002_1",
    ] {
        assert!(is_temporary(name), "{name:?}");
    }
    for form in [
        "tg_image_#.tiff",
        "tg_image_#.jpeg",
        "avatar_#.mp4",
        "avatar_#.jpg",
        "tgs_#.mp4",
        "tgs_#.jpg",
        "edited_#.mp4",
        "edited_video_#.mp4",
        "loom-image-#.png",
        "telegram_event_#.ics",
        "voice_trim_#.ogg",
        "voice_trim_source_#.ogg",
    ] {
        assert!(is_temporary(&form.replace('#', ID)), "{form}");
        assert!(!is_temporary(&form.replace('#', &ID.to_lowercase())), "{form}");
        assert!(!is_temporary(&form.replace('#', &ID[1..])), "{form}");
        assert!(!is_temporary(&format!("{}x", form.replace('#', ID))), "{form}");
        assert!(!is_temporary(&format!("x{}", form.replace('#', ID))), "{form}");
    }
}

#[test]
fn a_name_that_only_looks_like_ours_is_not_temporary() {
    for name in [
        "",
        "notes.txt",
        "film.mp4",
        "tg_image_cat.jpeg",
        "tg_image_.jpeg",
        "tg_image_1.",
        "tg_image_1.jpeg.bak.d",
        "tg_image_1.jpe g",
        "tg_image_\u{661}.jpeg",
        "tg_notes.txt",
        "tg_avatar_me.jpg",
        "tg_avatar_1.jpg\n\n",
        "tg_avatar_1.jpg ",
        "\ntg_avatar_1.jpg",
        "tg_preview_1.pdf",
        "tg_preview_1_2.tar.gz",
        "tg_preview_1_-2.pdf",
        "tg_preview_placeholder_.png",
        "tg_preview_placeholder_a\nb.png",
        "tg_preview_placeholder_a\u{2028}b.png",
        "loom-image-draft.png",
        "telegram_event_party.ics",
        "edited_film.mp4",
        "avatar_1.jpg",
        "tgs_pack.jpg",
        "edited_video_final.mp4",
        "ios_scan_report.pdf",
        "subject_sticker_cat.webp",
        "subject_sticker_--7.webp",
        "tg_temp_archive_1",
        "tg_temp_archive_1_2_3",
        "tg_temp_archive_1_",
        "0B8E7C1A-5D3F-4A2B-9C6D-1234567890A\u{e9}.mp4",
    ] {
        assert!(!is_temporary(name), "{name:?}");
    }
    assert!(!is_temporary(&format!("{ID}.mp4")));
    assert!(!is_temporary(&format!("voice_{ID}.ogg")));
}

#[test]
fn one_line_end_after_a_name_counts_only_where_the_pattern_of_today_accepts_it() {
    let accepted = !cfg!(target_vendor = "apple");
    for end in ["\n", "\u{b}", "\u{c}", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"] {
        assert_eq!(is_temporary(&format!("tg_avatar_1.jpg{end}")), accepted, "{end:?}");
        assert_eq!(is_temporary(&format!("tg_preview_placeholder_a.png{end}")), accepted, "{end:?}");
        assert_eq!(is_archive(&format!("tg_temp_archive_1{end}")), accepted, "{end:?}");
    }
    assert!(!is_temporary("tg_avatar_1.jpg\n\r"));
}

#[test]
fn an_archive_folder_has_one_or_two_numbers() {
    assert!(is_archive("tg_temp_archive_1"));
    assert!(is_archive("tg_temp_archive_1_2"));
    for name in ["tg_temp_archive_", "tg_temp_archive_1_", "tg_temp_archive_1_2_3", "tg_temp_archive_a", "tg_temp_archive_1.queued"] {
        assert!(!is_archive(name), "{name}");
    }
}

#[test]
fn a_question_that_cannot_be_read_is_refused() {
    let cases: [&[u8]; 10] = [b"", b"\x01", b"\x01one", b"\x01a\0b\0c", b"\x00a\0b", b"\x02x\0a\0b\0c\0d", b"\x03-1\0a\0b\0c", b"\x04a\0b", b"\x01\xff\0a", b"\x06a"];
    for message in cases {
        assert_eq!(answer(message), None, "{message:?}");
    }
}
