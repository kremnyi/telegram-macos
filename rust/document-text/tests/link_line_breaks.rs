use telegram_document_text::{Address, markdown};

fn linked(source: &str) -> Vec<String> {
    let allow = |address: &[u8]| Some(Address { text: address.to_vec(), is_safe: true });
    let page = markdown::read(source.as_bytes(), allow).0.unwrap();
    let runs = page.runs.iter().filter(|run| run.link.is_some());
    let text = |location: u32, length: u32| &page.text[location as usize..(location + length) as usize];
    runs.map(|run| String::from_utf8(text(run.location, run.length).to_vec()).unwrap()).collect()
}

#[test]
fn a_line_end_inside_the_text_of_a_link_keeps_the_words_apart() {
    assert_eq!(linked("[Cloud Development\nKit](https://a.b/)"), ["Cloud Development Kit"]);
    assert_eq!(linked("[Cloud Development\r\nKit](https://a.b/)"), ["Cloud Development Kit"]);
    assert_eq!(linked("[one  \ntwo](https://a.b/)"), ["one\ntwo"]);
    assert_eq!(linked("[one\\\ntwo](https://a.b/)"), ["one\ntwo"]);
}

#[test]
fn a_line_end_inside_the_description_of_a_picture_keeps_the_words_apart() {
    let page = markdown::read(b"![a red\ncircle](https://a.b/c.png)", |_| None).0.unwrap();
    assert_eq!(page.text, b"a red circle");
}
