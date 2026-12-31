import Foundation

/// The request x.com's web client makes for a page of bookmarks. X answers with an error if a feature it knows isn't mentioned.
enum XQuery {
    static let pageSize = 20
    static let builtInIDs = ["RV1g3b8n_SGOHwkqKYSCFw", "tmd4ifV8RHltzn8ymGg1aw"]

    static func url(id: String, cursor: String?) -> URL {
        var variables: [String: Any] = [
            "count": pageSize, "includePromotedContent": false, "withDownvotePerspective": false,
            "withReactionsMetadata": false, "withReactionsPerspective": false,
        ]
        variables["cursor"] = cursor
        let features = Dictionary(uniqueKeysWithValues: enabled.map { ($0, true) } + disabled.map { ($0, false) })
        var url = URLComponents(string: "https://x.com/i/api/graphql/\(id)/Bookmarks")!
        url.percentEncodedQuery = "variables=\(encoded(variables))&features=\(encoded(features))"
        return url.url!
    }

    /// Cursors can contain `+`, which `URLQueryItem` would leave to be read as a space.
    private static func encoded(_ object: Any) -> String {
        let json = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String(decoding: json, as: UTF8.self).addingPercentEncoding(withAllowedCharacters: unreserved)!
    }

    private static let enabled = [
        "articles_preview_enabled",
        "blue_business_profile_image_shape_enabled",
        "c9s_tweet_anatomy_moderator_badge_enabled",
        "communities_web_enable_tweet_community_results_fetch",
        "creator_subscriptions_tweet_preview_api_enabled",
        "freedom_of_speech_not_reach_fetch_enabled",
        "graphql_is_translatable_rweb_tweet_is_translatable_enabled",
        "graphql_timeline_v2_bookmark_timeline",
        "interactive_text_enabled",
        "longform_notetweets_consumption_enabled",
        "longform_notetweets_inline_media_enabled",
        "longform_notetweets_rich_text_read_enabled",
        "longform_notetweets_richtext_consumption_enabled",
        "post_ctas_fetch_enabled",
        "profile_label_improvements_pcf_label_in_post_enabled",
        "responsive_web_edit_tweet_api_enabled",
        "responsive_web_graphql_exclude_directive_enabled",
        "responsive_web_graphql_timeline_navigation_enabled",
        "responsive_web_grok_analysis_button_from_backend",
        "responsive_web_grok_image_annotation_enabled",
        "responsive_web_grok_imagine_annotation_enabled",
        "responsive_web_grok_share_attachment_enabled",
        "responsive_web_jetfuel_frame",
        "responsive_web_profile_redirect_enabled",
        "responsive_web_twitter_article_tweet_consumption_enabled",
        "responsive_web_twitter_blue_verified_badge_is_enabled",
        "rweb_tipjar_consumption_enabled",
        "rweb_video_screen_enabled",
        "rweb_video_timestamps_enabled",
        "standardized_nudges_misinfo",
        "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled",
        "tweetypie_unmention_optimization_enabled",
        "vibe_api_enabled",
        "view_counts_everywhere_api_enabled",
    ]

    private static let disabled = [
        "creator_subscriptions_quote_tweet_preview_enabled",
        "premium_content_api_read_enabled",
        "responsive_web_enhance_cards_enabled",
        "responsive_web_graphql_skip_user_profile_image_extensions_enabled",
        "responsive_web_grok_analyze_button_fetch_trends_enabled",
        "responsive_web_grok_analyze_post_followups_enabled",
        "responsive_web_grok_annotations_enabled",
        "responsive_web_grok_community_note_auto_translation_is_enabled",
        "responsive_web_grok_show_grok_translated_post",
        "responsive_web_media_download_video_enabled",
        "responsive_web_text_conversations_enabled",
        "tweet_awards_web_tipping_enabled",
        "verified_phone_label_enabled",
    ]
}
