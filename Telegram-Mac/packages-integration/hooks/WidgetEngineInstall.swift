import Foundation
import HTMLBubbles
import WidgetEngineXPC
import HTMLBubbles

func installWidgetEngineService() {
    let serviceName = MessageWidgetPolicy.engineServiceName(embedded: WidgetEngineXPC.embeddedServiceName(), fallback: MessageWidgetPolicy.engineServiceFallbackName)
    WidgetEngineXPC.install(serviceName: serviceName)
    HTMLWidgetSnapshot.previewHostFactory = { html, theme, width, options, renderer in
        WidgetEngineXPC.makePreviewHost(html: html, theme: theme, width: width, options: options, renderer: renderer)
    }
}
