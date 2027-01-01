use telegram_document_records::cards;

#[test]
fn apple_profiles_show_the_account_for_any_scheme_case() {
    for scheme in ["X-APPLE", "X-Apple", "x-apple"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Sam\r\n\
             X-SOCIALPROFILE;TYPE=\"twitter\":{scheme}:sam%5Flee\r\n\
             X-SOCIALPROFILE;TYPE=\"twitter\":https://example.org/sam\r\nEND:VCARD\r\n"
        );
        let parsed = cards(data.as_bytes()).unwrap();
        let fields = &parsed[0].fields;
        assert_eq!(fields[0].label.as_deref(), Some("Twitter"));
        assert_eq!(fields[0].value, "sam_lee");
        assert_eq!(fields[1].value, "https://example.org/sam");
    }
}

#[test]
fn types_can_be_quoted_separately_or_as_a_list() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Sam\r\n\
        TEL;TYPE=\"HOME\",\"FAX\":123\r\n\
        TEL;TYPE=voice,\"CELL\":456\r\n\
        TEL;TYPE=\"HOME,FAX\":789\r\n\
        EMAIL;TYPE=\"INTERNET\",\"WORK\":sam@example.org\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    let labels: Vec<_> = cards[0].fields.iter().filter_map(|field| field.label.as_deref()).collect();
    assert_eq!(labels, ["_$!<HomeFAX>!$_", "_$!<Mobile>!$_", "_$!<HomeFAX>!$_", "_$!<Work>!$_"]);
}
