use super::*;

#[test]
fn rfc4231_hmac_sha256_case_2() {
    let mac = hmac_sha256(b"Jefe", b"what do ya want for nothing?");
    assert_eq!(
        hex::encode(mac),
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
    );
}

#[test]
fn presign_put_binds_length_and_host_in_additional_headers() {
    let oss = OssConfig {
        enabled: true,
        direct_upload_enabled: true,
        endpoint: "https://oss-cn-shanghai-internal.aliyuncs.com".into(),
        presign_endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
        bucket: "echo-chat-media-prod-sh".into(),
        access_key_id: "LTAI_TEST".into(),
        access_key_secret: "SECRET_TEST".into(),
        root: "/".into(),
        ..OssConfig::default()
    };
    let signer = OssV4Signer::from_config(&oss).unwrap();
    let req = signer
        .presign_put(
            "tmp/uploads/ab/abc",
            "image/png",
            1234,
            Duration::from_secs(900),
        )
        .unwrap();
    assert_eq!(req.method, "PUT");
    assert!(req.url.starts_with(
        "https://echo-chat-media-prod-sh.oss-cn-shanghai.aliyuncs.com/tmp/uploads/ab/abc?"
    ));
    assert!(req.url.contains("x-oss-signature-version=OSS4-HMAC-SHA256"));
    assert!(req
        .url
        .contains("x-oss-additional-headers=content-length%3Bhost"));
    assert_eq!(
        req.headers.get("content-type").map(String::as_str),
        Some("image/png")
    );
    assert!(!req.headers.contains_key("content-length"));
}

#[test]
fn presign_get_embeds_rfc5987_disposition_and_content_type() {
    let oss = OssConfig {
        enabled: true,
        direct_download_enabled: true,
        endpoint: "https://oss-cn-shanghai-internal.aliyuncs.com".into(),
        presign_endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
        bucket: "echo-chat-media-prod-sh".into(),
        access_key_id: "LTAI_TEST".into(),
        access_key_secret: "SECRET_TEST".into(),
        ..OssConfig::default()
    };
    let signer = OssV4Signer::from_config(&oss).unwrap();
    let disp = content_disposition_header(false, "设计文档 2026.pdf");
    let req = signer
        .presign_get(
            "blobs/sha256/ba/78/ba78",
            "application/pdf",
            &disp,
            Some("private, max-age=900"),
            Duration::from_secs(900),
        )
        .unwrap();
    assert_eq!(req.method, "GET");
    assert!(!req.url.contains("response-content-type="));
    assert!(req.url.contains("response-content-disposition="));
    assert!(req.url.contains("x-oss-additional-headers=host"));

    let cname_signer = OssV4Signer::from_config(&OssConfig {
        presign_endpoint: "https://media.example.com".into(),
        presign_addressing_style: "path".into(),
        ..oss
    })
    .unwrap();
    let cname_req = cname_signer
        .presign_get(
            "blobs/sha256/ba/78/ba78",
            "application/pdf",
            &disp,
            Some("private, max-age=900"),
            Duration::from_secs(900),
        )
        .unwrap();
    assert!(cname_req
        .url
        .contains("response-content-type=application%2Fpdf"));
}

#[test]
fn rfc5987_disposition_preserves_utf8_names() {
    let header = content_disposition_header(false, "设计文档 2026.pdf");
    assert!(header.starts_with("attachment; filename=\""));
    assert!(header.contains("filename*=UTF-8''%E8%AE%BE%E8%AE%A1%E6%96%87%E6%A1%A3%202026.pdf"));
}

#[test]
fn multipart_init_uses_unsigned_payload_and_requested_encryption() {
    let signer = OssV4Signer::from_config(&OssConfig {
        endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
        bucket: "test-attachments".into(),
        server_side_encryption: "AES256".into(),
        ..OssConfig::default()
    })
    .unwrap();
    let (url, headers) = signer
        .sign_server_request(
            "POST",
            "tmp/uploads/sample",
            BTreeMap::from([("uploads".to_owned(), None)]),
            signer.upload_headers("application/octet-stream"),
        )
        .unwrap();
    assert!(url.ends_with("?uploads"));
    assert_eq!(headers["x-oss-content-sha256"], "UNSIGNED-PAYLOAD");
    assert_eq!(headers["x-oss-server-side-encryption"], "AES256");
}

#[test]
fn apk_and_ipa_packages_avoid_oss_default_domain_restrictions() {
    assert!(is_oss_restricted_package("release-v1.APK", "application/octet-stream"));
    assert!(is_oss_restricted_package("app.ipa", "application/octet-stream"));
    assert!(is_oss_restricted_package(
        "blob",
        "application/vnd.android.package-archive"
    ));
    assert!(!is_oss_restricted_package("report.pdf", "application/pdf"));
    assert!(!is_oss_restricted_package("photo.png", "image/png"));

    let default_signer = OssV4Signer::from_config(&OssConfig {
        endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
        presign_endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
        bucket: "echo-chat-media-prod-sh".into(),
        ..OssConfig::default()
    })
    .unwrap();
    assert!(default_signer.uses_default_presign_endpoint());
    assert_eq!(
        default_signer
            .upload_headers("application/vnd.android.package-archive")
            .get("content-type")
            .map(String::as_str),
        Some("application/octet-stream")
    );

    let cname_signer = OssV4Signer::from_config(&OssConfig {
        region: "cn-shanghai".into(),
        endpoint: "https://media.example.com".into(),
        presign_endpoint: "https://media.example.com".into(),
        presign_addressing_style: "cname".into(),
        bucket: "echo-chat-media-prod-sh".into(),
        ..OssConfig::default()
    })
    .unwrap();
    assert!(!cname_signer.uses_default_presign_endpoint());
    assert_eq!(
        cname_signer
            .upload_headers("application/vnd.android.package-archive")
            .get("content-type")
            .map(String::as_str),
        Some("application/vnd.android.package-archive")
    );
}
