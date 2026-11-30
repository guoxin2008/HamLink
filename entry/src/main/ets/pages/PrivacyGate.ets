/**
 * 首启动隐私政策弹窗（上架合规）
 * 华为应用市场审核要求：应用首次启动需展示隐私政策，用户同意后方可使用
 */
@Component
export struct PrivacyGate {
  onAgree: () => void = () => {};
  onDecline: () => void = () => {};

  build() {
    Column({ space: 16 }) {
      // ===== 标题 =====
      Column({ space: 6 }) {
        Text('业余无线电工具箱')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text('HamLink')
          .fontSize(13)
          .fontColor($r('app.color.accent'))
      }
      .margin({ top: 40 })

      Text('隐私政策摘要')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .alignSelf(ItemAlign.Start)

      // ===== 政策正文 =====
      Scroll() {
        Column({ space: 10 }) {
          this.Section('📍 位置信息',
            '用于确定本台 Maidenhead 网格坐标、计算通联距离与方位角、APRS 位置信标。仅在您使用定位相关功能时获取，不进行后台持续追踪。')
          this.Section('🎤 麦克风',
            '用于采集音频以接收和解码 FT8 / CW 信号。仅在您主动开启解码功能时使用，不进行环境监听，不保存原始录音。')
          this.Section('📒 通联记录',
            '呼号、频率、模式等 QSO 数据仅存储在设备本地数据库中，除非您主动配置同步，不会上传至任何服务器。')
          this.Section('🔐 账号凭据',
            'QRZ / LoTW / ClubLog / eQSL 等服务的密码与 API Key 使用系统关键资产存储（AssetStore）加密保管，不以明文形式保存。')
          this.Section('🌐 第三方数据源',
            '应用从 hamqsl.com / NOAA SWPC 获取太阳活动数据，连接 DX 集群、RBN、APRS-IS 等业余无线电网络服务。仅传输电台通联相关数据。')
          this.Section('🗑️ 数据删除',
            '卸载应用即删除全部本地数据。您可随时在应用内清除通联日志与账号配置。')
          this.Section('⚖️ 使用规范',
            '使用发信、信标等功能需持有当地业余无线电操作执照，并遵守无线电管理法规。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .padding(14)
      .backgroundColor($r('app.color.card_bg'))
      .borderRadius(12)
      .align(Alignment.TopStart)

      // ===== 按钮 =====
      Row({ space: 12 }) {
        Button('不同意并退出')
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.card_bg'))
          .layoutWeight(1)
          .onClick(() => { this.onDecline(); })
        Button('同意并继续')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.accent'))
          .layoutWeight(1)
          .onClick(() => { this.onAgree(); })
      }
      .width('100%')
      .margin({ bottom: 24 })

      Text('点击「同意并继续」表示您已阅读并同意上述隐私政策')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor($r('app.color.page_bg'))
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  Section(title: string, body: string) {
    Column({ space: 3 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(body)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .lineHeight(18)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
