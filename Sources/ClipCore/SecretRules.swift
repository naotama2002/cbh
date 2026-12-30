import Foundation

// secretlint（https://github.com/secretlint/secretlint, MIT License, © azu）の
// おすすめ規則（@secretlint/secretlint-rule-preset-recommend）の正規表現とチェックを、
// NSRegularExpression で動くように書き直したもの。規則の順番も secretlint に合わせている。
//
// 書き換えた点:
// - JavaScript の \b・\w・\d は ASCII 限定なので、[A-Za-z0-9_] などに置き換えた（B は ASCII の単語境界）。
// - aws の AWSAccessKeyID と AWSAccountID は secretlint でも既定で無効（enableIDScanRule: false）なので入れていない。
// - npm の _authToken と gcp は、secretlint ではファイル名（.npmrc・.json）が分かるときだけ調べる。
//   クリップボードには名前がないため、名前がないときも調べる（SecretScanner.scan の fileName を参照）。
// - allows（除外パターンの設定）は、いまは持たない。

enum SecretRules {
    private static let B = asciiWordBoundary

    static let patterns: [SecretPattern] = {
        let groups: [[SecretPattern]] = [
            aws, privateKey, npm, basicAuth, slack, sendgrid, shopify, stripe, github, gitlab, grafana,
            openai, anthropic, groq, huggingface, linear, notion, onePassword, databaseConnectionString,
            hashicorpVault, vercel, databricks, docker, figma, cloudflare, tailscale, digitalocean,
            doppler, nuntiq, postman, pypi, replicate, rubygems, sentry, supabase, telegram,
        ]
        return groups.flatMap { $0 }
    }()

    // MARK: aws

    private static let awsExampleSecret = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"

    static let aws: [SecretPattern] = [
        SecretPattern(
            "aws", "AWS のシークレットアクセスキー",
            #"["']?(?:AWS|aws|Aws)?_?(?:SECRET|secret|Secret)_?(?:ACCESS|access|Access)_?(?:KEY|key|Key)["']?\s*(?::|=>|=)\s*["']?(?<secret>[A-Za-z0-9/\+=]{40})["']?"# + B,
            keywords: ["secret_access", "secretaccess"],
            scope: .file,
            reportGroup: "secret",
            validate: { m, _ in m.group("secret") != awsExampleSecret }
        ),
        SecretPattern(
            "aws", "AWS Bedrock の API キー",
            #"(?<![\p{Alphabetic}0-9_+/-])ABSK[A-Za-z0-9+/]{109,269}={0,2}(?![A-Za-z0-9+/=])"#,
            keywords: ["ABSK"]
        ),
        SecretPattern(
            "aws", "AWS Bedrock の API キー",
            #"(?<![\p{Alphabetic}0-9_-])bedrock-api-key-YmVkcm9jay5hbWF6b25hd3MuY29t[A-Za-z0-9+/]{100,5000}={0,2}(?![A-Za-z0-9+/=])"#,
            keywords: ["bedrock-api-key-YmVkcm9jay5hbWF6b25hd3MuY29t"]
        ),
    ]

    // MARK: privatekey

    static let privateKey: [SecretPattern] = [
        SecretPattern(
            "privatekey", "秘密鍵",
            #"-----BEGIN[ ]?(?:(?:RSA|DSA|EC|OPENSSH|PGP) )?PRIVATE KEY(?: BLOCK)?-----\n?([A-Za-z0-9+/=\s\\]{100,10000})\n?-----END[ ]?(?:(?:RSA|DSA|EC|OPENSSH|PGP) )?PRIVATE KEY(?: BLOCK)?-----"#,
            keywords: ["PRIVATE KEY"],
            scope: .file,
            validate: { m, _ in PrivateKeyCheck.isValid(m.capture(1) ?? "") }
        ),
    ]

    // MARK: npm

    private static func isPackageFile(_ name: String?) -> Bool {
        guard let name else { return true }
        return name.hasSuffix("package.json") || name.hasSuffix("package-lock.json")
    }

    static let npm: [SecretPattern] = [
        SecretPattern(
            "npm", "npm のトークン",
            #"https?://(?<secret>.{1,256}):x-oauth-basic@github.com/"#,
            keywords: [":x-oauth-basic@github"],
            reportGroup: "secret",
            validate: { _, fileName in isPackageFile(fileName) }
        ),
        SecretPattern(
            "npm", "npm のトークン（.npmrc）",
            #"_authToken=(?<secret>[^$].*)"#,
            keywords: ["_authToken="],
            scope: .file,
            reportGroup: "secret",
            validate: { _, fileName in
                // 名前がないクリップボードでは調べる（secretlint は .npmrc のときだけ）。
                guard let fileName else { return true }
                return !isPackageFile(fileName) && fileName.hasSuffix(".npmrc")
            }
        ),
        SecretPattern(
            "npm", "npm のトークン",
            #"(?<!\p{L})npm_[A-Za-z0-9_]{36}(?![A-Za-z0-9_])"#,
            keywords: ["npm_"]
        ),
    ]

    // MARK: basicauth

    static let basicAuth: [SecretPattern] = [
        SecretPattern(
            "basicauth", "URL の中のパスワード",
            #"(?<protocol>(?:https?|ftp|ftps))://(?<user>[-a-zA-Z0-9_]{1,256}):(?<password>[-a-zA-Z0-9_]{1,256})@[-a-zA-Z0-9%._+~#=]{1,256}\.[a-zA-Z0-9()]{1,6}"# + B,
            keywords: ["http://", "https://", "ftp://", "ftps://"],
            validate: { m, _ in
                guard let user = m.group("user"), let password = m.group("password") else { return false }
                return CredentialChecks.isLikelyRealBasicAuth(user: user, password: password)
            }
        ),
    ]

    // MARK: slack

    static let slack: [SecretPattern] = [
        SecretPattern(
            "slack", "Slack のトークン",
            B + #"(?:xoxb|xoxp|xapp|xoxa|xoxo|xoxr)-(?:[0-9]-)?(?:[0-9]{0,39}[a-zA-Z][a-zA-Z0-9]{0,39}-){0,2}[0-9]{2,40}-(?:[a-zA-Z0-9]{1,40}-){0,4}[a-zA-Z0-9]{6,}"# + B,
            keywords: ["xoxb-", "xoxp-", "xapp-", "xoxa-", "xoxo-", "xoxr-"]
        ),
        SecretPattern(
            "slack", "Slack の Incoming Webhook の URL",
            #"https://hooks\.slack\.com/services/T[a-zA-Z0-9]{1,40}/B[a-zA-Z0-9]{1,40}/[a-zA-Z0-9]{1,40}"#,
            caseInsensitive: true,
            keywords: ["hooks.slack.com/services/"]
        ),
        SecretPattern(
            "slack", "Slack のトークン",
            #"(?<![\p{Alphabetic}0-9_.-])xoxe(?:\.xox[bp]|\.xapp)?-[0-9]-[a-zA-Z0-9]{140,180}(?![a-zA-Z0-9_-])"#,
            keywords: ["xoxe.xox", "xoxe.xapp-", "xoxe-"]
        ),
        SecretPattern(
            "slack", "Slack のワークフローの Webhook の URL",
            #"https://hooks\.slack\.com/(?:triggers/[TE][A-Z0-9]{6,14}/[0-9]{10,20}/[a-f0-9]{32}|workflows/[TE][A-Z0-9]{6,14}/A[A-Z0-9]{6,14}/[0-9]{6,20}/[a-zA-Z0-9]{16,40})(?![a-zA-Z0-9])"#,
            keywords: ["hooks.slack.com/triggers/", "hooks.slack.com/workflows/"]
        ),
    ]

    // MARK: sendgrid / shopify / stripe

    static let sendgrid: [SecretPattern] = [
        SecretPattern(
            "sendgrid", "SendGrid の API キー",
            #"(?<!\p{L})SG\.[A-Za-z0-9_]{1,128}\.[A-Za-z0-9_]{1,128}([-_]?)[A-Za-z0-9_]{1,128}(?![A-Za-z0-9_])"#,
            keywords: ["SG."],
            validate: { m, _ in m.text.utf16.count == 69 }
        ),
    ]

    static let shopify: [SecretPattern] = [
        SecretPattern(
            "shopify", "Shopify のトークン",
            #"(?<!\p{L})(shppa|shpca|shpat|shpss)_[a-zA-Z0-9]{32,64}(?![a-zA-Z0-9])"#,
            keywords: ["shppa_", "shpca_", "shpat_", "shpss_"]
        ),
    ]

    static let stripe: [SecretPattern] = [
        SecretPattern(
            "stripe", "Stripe のキー",
            #"(?<!\p{L})(?<prefix>sk_live|sk_test|rk_live|rk_test)_[a-zA-Z0-9]{24,99}(?![a-zA-Z0-9])"#,
            keywords: ["sk_live_", "sk_test_", "rk_live_", "rk_test_"]
        ),
    ]

    // MARK: github

    static let github: [SecretPattern] = [
        SecretPattern(
            "github", "GitHub のトークン",
            #"(?<!\p{L})(?<type>ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9_]{36}(?![A-Za-z0-9_])"#,
            keywords: ["ghp_", "gho_", "ghu_", "ghs_", "ghr_"],
            validate: { m, _ in SecretChecks.githubChecksumIsValid(m.text) }
        ),
        SecretPattern(
            "github", "GitHub のトークン",
            #"(?<!\p{L})(?<type>github_pat)_[A-Za-z0-9_]{82}(?![A-Za-z0-9_])"#,
            keywords: ["github_pat_"]
        ),
        SecretPattern(
            "github", "GitHub のトークン",
            #"(?<!\p{L})(?<type>ghs)_[0-9]{1,20}_[A-Za-z0-9_-]{1,1000}\.[A-Za-z0-9_-]{1,10000}\.[A-Za-z0-9_-]{1,1000}(?![A-Za-z0-9_-])"#,
            keywords: ["ghs_"]
        ),
    ]

    // MARK: gitlab

    private static func gitlabToken(_ pattern: String, _ keywords: [String]) -> SecretPattern {
        SecretPattern("gitlab", "GitLab のトークン", pattern, keywords: keywords)
    }

    static let gitlab: [SecretPattern] = [
        gitlabToken(#"(?<!\p{L})glpat-[A-Za-z0-9_-]{20,128}(?![A-Za-z0-9_-])"#, ["glpat-"]),
        gitlabToken(#"(?<!\p{L})gloas-[A-Za-z0-9_-]{64}(?![A-Za-z0-9_-])"#, ["gloas-"]),
        gitlabToken(#"(?<!\p{L})gldt-[A-Za-z0-9_-]{20}(?![A-Za-z0-9_-])"#, ["gldt-"]),
        gitlabToken(
            #"(?<!\p{L})glrtr?-(?:t[0-9]_)?(?:[A-Za-z0-9_-]{27,300}\.(?:[0-9a-z]{2}\.)?[0-9a-z]{9}|[A-Za-z0-9_-]{20})(?![A-Za-z0-9_-])"#,
            ["glrt-", "glrtr-"]
        ),
        gitlabToken(#"(?<!\p{L})glcbt-[A-Za-z0-9]{1,5}_[A-Za-z0-9_-]{20}(?![A-Za-z0-9_-])"#, ["glcbt-"]),
        gitlabToken(#"(?<!\p{L})glptt-(?:[a-f0-9]{40}|[A-Za-z0-9_-]{20})(?![A-Za-z0-9_-])"#, ["glptt-"]),
        gitlabToken(#"(?<!\p{L})glft-(?:[a-f0-9]{64}-[0-9]{1,20}|[A-Za-z0-9_-]{20})(?![A-Za-z0-9_-])"#, ["glft-"]),
        gitlabToken(#"(?<!\p{L})glimt-[a-z0-9]{23,25}(?![A-Za-z0-9_-])"#, ["glimt-"]),
        gitlabToken(
            #"(?<!\p{L})glagent-(?:[A-Za-z0-9_-]{27,300}\.(?:[0-9a-z]{2}\.)?[0-9a-z]{9}|[A-Za-z0-9_-]{50})(?![A-Za-z0-9_-])"#,
            ["glagent-"]
        ),
        gitlabToken(#"(?<!\p{L})glsoat-[A-Za-z0-9_-]{20}(?![A-Za-z0-9_-])"#, ["glsoat-"]),
        gitlabToken(#"(?<!\p{L})glffct-[A-Za-z0-9_-]{20}(?![A-Za-z0-9_-])"#, ["glffct-"]),
    ]

    // MARK: grafana / openai / anthropic / groq / huggingface / linear / notion

    static let grafana: [SecretPattern] = [
        SecretPattern("grafana", "Grafana のトークン", #"(?<!\p{L})glc_[A-Za-z0-9+/]{32,400}={0,2}(?![A-Za-z0-9+/=])"#, keywords: ["glc_"]),
        SecretPattern("grafana", "Grafana のトークン", #"(?<!\p{L})glsa_[A-Za-z0-9]{32}_[A-Fa-f0-9]{8}(?![A-Fa-f0-9])"#, keywords: ["glsa_"]),
    ]

    static let openai: [SecretPattern] = [
        SecretPattern(
            "openai", "OpenAI の API キー",
            #"sk-(?:proj|svcacct|admin)-(?:[A-Za-z0-9_-]{74}|[A-Za-z0-9_-]{58})T3BlbkFJ(?:[A-Za-z0-9_-]{74}|[A-Za-z0-9_-]{58})"# + B + #"|sk-[a-zA-Z0-9]{20}T3BlbkFJ[a-zA-Z0-9]{20}"#,
            keywords: ["T3BlbkFJ"]
        ),
    ]

    static let anthropic: [SecretPattern] = [
        SecretPattern("anthropic", "Anthropic の API キー", #"(?<!\p{L})sk-ant-api0[0-9]-[A-Za-z0-9_-]{90,128}AA(?![A-Za-z0-9_-])"#, keywords: ["sk-ant-api0"]),
        SecretPattern("anthropic", "Anthropic の API キー", #"(?<!\p{L})sk-ant-admin[0-9]{2}-[A-Za-z0-9_-]{90,128}AA(?![A-Za-z0-9_-])"#, keywords: ["sk-ant-admin"]),
        SecretPattern("anthropic", "Anthropic のトークン", #"(?<!\p{L})sk-ant-o[ar]t[0-9]{2}-[A-Za-z0-9_-]{90,128}AA(?![A-Za-z0-9_-])"#, keywords: ["sk-ant-oat", "sk-ant-ort"]),
        SecretPattern("anthropic", "Anthropic のトークン", #"(?<!\p{L})sk-ant-ocs[0-9]{2}-[A-Za-z0-9_-]{90,128}AA(?![A-Za-z0-9_-])"#, keywords: ["sk-ant-ocs"]),
    ]

    static let groq: [SecretPattern] = [
        SecretPattern("groq", "Groq の API キー", #"(?<!\p{L})gsk_[a-zA-Z0-9]{52}(?![a-zA-Z0-9])"#, keywords: ["gsk_"]),
    ]

    static let huggingface: [SecretPattern] = [
        SecretPattern("huggingface", "Hugging Face のトークン", #"(?<!\p{L})hf_[a-zA-Z]{34}(?![a-zA-Z])"#, keywords: ["hf_"]),
    ]

    static let linear: [SecretPattern] = [
        SecretPattern("linear", "Linear の API キー", #"(?<!\p{L})lin_api_[a-zA-Z0-9_]{32,128}(?![a-zA-Z0-9_])"#, keywords: ["lin_api_"]),
        SecretPattern("linear", "Linear の OAuth トークン", #"(?<!\p{L})lin_oauth_[a-zA-Z0-9_]{32,128}(?![a-zA-Z0-9_])"#, keywords: ["lin_oauth_"]),
    ]

    static let notion: [SecretPattern] = [
        SecretPattern("notion", "Notion のトークン", #"(?<!\p{L})ntn_[0-9]{11}[A-Za-z0-9]{35}(?![A-Za-z0-9])"#, keywords: ["ntn_"]),
    ]

    // MARK: 1password

    static let onePassword: [SecretPattern] = [
        SecretPattern(
            "1password", "1Password のサービスアカウントトークン",
            #"(?<!\p{L})ops_(ey[A-Za-z0-9+/=]{100,1280}fQ={0,2})(?![A-Za-z0-9+/=])"#,
            keywords: ["ops_"],
            validate: { m, _ in SecretChecks.isJSONContainer(base64: m.capture(1) ?? "") }
        ),
    ]

    // MARK: database-connection-string

    static let databaseConnectionString: [SecretPattern] = [
        SecretPattern(
            "database-connection-string", "MongoDB の接続文字列のパスワード",
            #"mongodb(?:\+srv)?://(?:(?<username>[^:/\s]{1,100}):(?<password>[^@/\s]{1,200})@)?(?<host>[^/\s?]{1,100})(?:/(?<database>[^?\s]{0,100}))?(?:\?(?<options>[^\s]{0,500}))?"#,
            caseInsensitive: true,
            keywords: ["mongodb://", "mongodb+srv://"],
            validate: CredentialChecks.validateDatabaseURL
        ),
        SecretPattern(
            "database-connection-string", "MySQL の接続文字列のパスワード",
            #"(?:jdbc:)?mysql(?:x)?://(?:(?<username>[^:/\s]{1,100}):(?<password>[^@/\s]{1,200})@)?(?<host>[^/\s?]{1,100})(?:/(?<database>[^?\s]{0,100}))?(?:\?(?<options>[^\s]{0,500}))?"#,
            caseInsensitive: true,
            keywords: ["mysql://", "mysqlx://"],
            validate: CredentialChecks.validateDatabaseURL
        ),
        SecretPattern(
            "database-connection-string", "PostgreSQL の接続文字列のパスワード",
            #"postgres(?:ql)?://(?:(?<username>[^:/\s]{1,100}):(?<password>[^@/\s]{1,200})@)?(?<host>[^/\s?]{1,100})(?:/(?<database>[^?\s]{0,100}))?(?:\?(?<options>[^\s]{0,500}))?"#,
            caseInsensitive: true,
            keywords: ["postgres://", "postgresql://"],
            validate: CredentialChecks.validateDatabaseURL
        ),
    ]

    // MARK: hashicorp-vault / vercel / databricks

    static let hashicorpVault: [SecretPattern] = [
        SecretPattern("hashicorp-vault", "HashiCorp Vault のトークン", #"(?<!\p{L})hvs\.[A-Za-z0-9_-]{90,120}(?![A-Za-z0-9_-])"#, keywords: ["hvs."]),
        SecretPattern("hashicorp-vault", "HashiCorp Vault のトークン", #"(?<!\p{L})hvb\.[A-Za-z0-9_-]{138,300}(?![A-Za-z0-9_-])"#, keywords: ["hvb."]),
        SecretPattern("hashicorp-vault", "HashiCorp Vault のトークン", #"(?<!\p{L})hvr\.[A-Za-z0-9_-]{90,120}(?![A-Za-z0-9_-])"#, keywords: ["hvr."]),
    ]

    static let vercel: [SecretPattern] = [
        SecretPattern(
            "vercel", "Vercel のトークン",
            #"(?<!\p{L})(?<prefix>vcp|vci|vca|vcr|vck)_[A-Za-z0-9]{20,60}(?![A-Za-z0-9])"#,
            keywords: ["vcp_", "vci_", "vca_", "vcr_", "vck_"]
        ),
    ]

    static let databricks: [SecretPattern] = [
        SecretPattern("databricks", "Databricks のトークン", #"(?<!\p{L})dapi[A-Fa-f0-9]{32}(?:-[0-9])?(?![A-Fa-f0-9])"#, keywords: ["dapi"]),
        SecretPattern("databricks", "Databricks のトークン", #"(?<![\p{Alphabetic}0-9_])dose[a-f0-9]{32}(?![\p{Alphabetic}0-9_])"#, keywords: ["dose"]),
    ]

    // MARK: docker

    /// Docker のドキュメントに載っている見本のキー（秘密ではない）。
    /// 文字列を分けているのは、GitHub の push protection に本物と間違われないようにするため。
    private static let dockerSwarmExamples: Set<String> = [
        "+MrE8NgAyKj5r3NcR4FiQMdgu+7W72urH0EZeSmP/0Y",
        "8jDgbUNlJtUe5P/lcr9IXGVxqZpZUXPzd+qzcGp4ZYA",
        "WuYH/IX284+lRcXuoVf38viIDK3HJEKY13MIHX+tTt8",
        "7c37Cc8654o6p38HnroywCi19pllOnGtbdZEgtKxZu8",
    ].reduce(into: Set<String>()) { $0.insert("SWMKEY-1-" + $1) }

    static let docker: [SecretPattern] = [
        SecretPattern("docker", "Docker のアクセストークン", #"(?<!\p{L})dckr_pat_[a-zA-Z0-9_-]{27}(?![a-zA-Z0-9_-])"#, keywords: ["dckr_pat_"]),
        SecretPattern("docker", "Docker の組織アクセストークン", #"(?<!\p{L})dckr_oat_[a-zA-Z0-9_-]{27,32}(?![a-zA-Z0-9_-])"#, keywords: ["dckr_oat_"]),
        SecretPattern(
            "docker", "Docker Swarm のロック解除キー",
            #"(?<![\p{Alphabetic}0-9_-])SWMKEY-1-[A-Za-z0-9+/]{43}(?![A-Za-z0-9+/])"#,
            keywords: ["SWMKEY-1-"],
            validate: { m, _ in !dockerSwarmExamples.contains(m.text) }
        ),
    ]

    // MARK: figma / cloudflare / tailscale / digitalocean

    static let figma: [SecretPattern] = [
        SecretPattern("figma", "Figma のトークン", #"(?<!\p{L})figd_[A-Za-z0-9_-]{40,200}(?![A-Za-z0-9_-])"#, keywords: ["figd_"]),
    ]

    static let cloudflare: [SecretPattern] = [
        SecretPattern(
            "cloudflare", "Cloudflare の API キー",
            #"(?<!\p{L})(?<prefix>cfk|cfut|cfat)_[A-Za-z0-9]{40}[0-9a-f]{8}(?![A-Za-z0-9])"#,
            keywords: ["cfk_", "cfut_", "cfat_"]
        ),
        SecretPattern(
            "cloudflare", "Cloudflare のトークン",
            #"(?<![\p{Alphabetic}0-9_])v1\.0-[a-f0-9]{24}-[a-f0-9]{146}(?![A-Za-z0-9_-])"#,
            keywords: ["v1.0-"]
        ),
    ]

    static let tailscale: [SecretPattern] = [
        SecretPattern(
            "tailscale", "Tailscale のキー",
            #"(?<!\p{L})tskey-(?<type>[a-z]{2,20})-[0-9A-Za-z_]{8,40}-[0-9A-Za-z_]{16,60}(?![0-9A-Za-z_])"#,
            keywords: ["tskey-"]
        ),
    ]

    static let digitalocean: [SecretPattern] = [
        SecretPattern("digitalocean", "DigitalOcean のトークン", #"(?<![\p{Alphabetic}0-9_])dop_v1_[a-f0-9]{64}(?![\p{Alphabetic}0-9_])"#, keywords: ["dop_v1_"]),
        SecretPattern("digitalocean", "DigitalOcean のトークン", #"(?<![\p{Alphabetic}0-9_])doo_v1_[a-f0-9]{64}(?![\p{Alphabetic}0-9_])"#, keywords: ["doo_v1_"]),
        SecretPattern("digitalocean", "DigitalOcean のトークン", #"(?<![\p{Alphabetic}0-9_])dor_v1_[a-f0-9]{64}(?![\p{Alphabetic}0-9_])"#, keywords: ["dor_v1_"]),
    ]

    // MARK: doppler

    private static func dopplerToken(_ kind: String) -> SecretPattern {
        SecretPattern(
            "doppler", "Doppler のトークン",
            #"(?<![\p{L}\p{N}_])dp\."# + kind + #"\.[A-Za-z0-9]{40,44}(?![\p{L}\p{N}_])"#,
            keywords: ["dp.\(kind)."]
        )
    }

    static let doppler: [SecretPattern] = [
        dopplerToken("pt"),
        SecretPattern(
            "doppler", "Doppler のトークン",
            #"(?<![\p{L}\p{N}_])dp\.st\.(?:[a-z0-9_-]{2,35}\.)?(?<secret>[A-Za-z0-9]{40,44})(?![\p{L}\p{N}_]|\.[A-Za-z0-9])"#,
            keywords: ["dp.st."]
        ),
        dopplerToken("sa"),
        dopplerToken("said"),
        dopplerToken("ct"),
        dopplerToken("scim"),
        dopplerToken("audit"),
    ]

    // MARK: nuntiq / postman / pypi / replicate / rubygems

    static let nuntiq: [SecretPattern] = [
        SecretPattern(
            "nuntiq", "Nuntiq の API キー",
            #"(?<![\p{Alphabetic}0-9_-])nuntiq_(?<kind>ck|pk|rs)_(?:live|test|dev)_[0-9a-f]{8}_(?<random>[A-Za-z0-9_-]{43})(?<sum>[0-9A-Za-z]{6})(?![A-Za-z0-9_-])"#,
            keywords: ["nuntiq_"],
            validate: { m, _ in SecretChecks.nuntiqChecksum(m.group("random") ?? "") == m.group("sum") }
        ),
    ]

    static let postman: [SecretPattern] = [
        SecretPattern("postman", "Postman の API キー", #"(?<![\p{Alphabetic}0-9_])PMAK-[A-Fa-f0-9]{24}-[A-Fa-f0-9]{34}(?![\p{Alphabetic}0-9_])"#, keywords: ["PMAK-"]),
    ]

    static let pypi: [SecretPattern] = [
        SecretPattern("pypi", "PyPI のトークン", #"(?<![\p{Alphabetic}0-9_])pypi-AgEIcHlwaS5vcmc[A-Za-z0-9_-]{50,22000}(?![\p{Alphabetic}0-9_-])"#, keywords: ["pypi-AgEIcHlwaS5vcmc"]),
    ]

    static let replicate: [SecretPattern] = [
        SecretPattern("replicate", "Replicate の API トークン", #"(?<![\p{L}\p{N}_])r8_[A-Za-z0-9_-]{37}(?![\p{L}\p{N}_-])"#, keywords: ["r8_"]),
    ]

    static let rubygems: [SecretPattern] = [
        SecretPattern("rubygems", "RubyGems の API キー", #"(?<![\p{L}\p{N}_])rubygems_[a-f0-9]{48}(?![\p{L}\p{N}_])"#, keywords: ["rubygems_"]),
    ]

    // MARK: sentry / supabase / telegram

    static let sentry: [SecretPattern] = [
        SecretPattern(
            "sentry", "Sentry の組織トークン",
            #"(?<!\p{L})sntrys_(?<payload>[A-Za-z0-9+/_-]{10,4096}={0,2})_[A-Za-z0-9+/_-]{43}(?![\p{Alphabetic}0-9_+/=-])"#,
            keywords: ["sntrys_"],
            validate: { m, _ in SecretChecks.isSentryOrganizationPayload(m.group("payload") ?? "") }
        ),
        SecretPattern("sentry", "Sentry の個人トークン", #"(?<!\p{L})sntryu_[a-f0-9]{64}(?![\p{Alphabetic}0-9_])"#, keywords: ["sntryu_"]),
        SecretPattern("sentry", "Sentry のアプリのトークン", #"(?<!\p{L})sntrya_[a-f0-9]{64}(?![\p{Alphabetic}0-9_])"#, keywords: ["sntrya_"]),
    ]

    /// Supabase CLI のローカル環境の固定キー（秘密ではない）。
    private static let supabaseLocalKey = "sb_secret_" + "N7UND0UgjKTVK-Uodkm0Hg_xSvEMPvz"

    static let supabase: [SecretPattern] = [
        SecretPattern("supabase", "Supabase のアクセストークン", #"(?<![\p{L}\p{N}_])sbp_(?:oauth_|v0_)?[a-f0-9]{40}(?![\p{L}\p{N}_])"#, keywords: ["sbp_"]),
        SecretPattern(
            "supabase", "Supabase のシークレットキー",
            #"(?<![\p{L}\p{N}_])sb_secret_[A-Za-z0-9_-]{31}(?![A-Za-z0-9_-])"#,
            keywords: ["sb_secret_"],
            validate: { m, _ in m.text != supabaseLocalKey }
        ),
    ]

    static let telegram: [SecretPattern] = [
        SecretPattern(
            "telegram", "Telegram のボットトークン",
            #"(?=[0-9]{5})(?:(?<![\p{Alphabetic}0-9_])|(?<=/bot))[0-9]{5,16}:(?<secret>A[A-Za-z0-9_-]{34})(?![\p{Alphabetic}0-9_-])"#,
            keywords: [":A"]
        ),
    ]
}
