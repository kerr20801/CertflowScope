# 中央簽發機（跑 win-acme 的那台）使用。複製成 central.psd1 後修改；central.psd1 不進版控。
@{
    # 共用資料夾（SMB）。結構：staging\ released\ released-canary\ status\ archive\
    SharePath  = '\\certsrv\certflow'
    # 選用：新憑證進 staging 時通知（Mattermost / Slack 相容的 Incoming Webhook）
    WebhookUrl = ''
}
