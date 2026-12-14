-- Oversigt over event-kataloger (fase 0.4).
return {
    schema = "packages.bridge.interfaces.events.schema",
    catalogs = {
        bifrostNet = "packages.bridge.interfaces.events.bifrost_net",
        bifrostNui = "packages.bridge.interfaces.events.bifrost_nui",
        products = "packages.bridge.interfaces.events.products",
        internal = "packages.bridge.interfaces.events.internal",
        external = "packages.bridge.interfaces.events.external",
    },
}
