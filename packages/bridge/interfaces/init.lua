-- Oversigt over alle grænseflader (fase 0.4). Bruges af loader, kontrakttests og dokumentation.
-- Nøglen er den type, der bruges i Bridge.has(<type>, <kapabilitet>) og i Config.Adapters.

return {
    framework = "packages.bridge.interfaces.framework",
    permissions = "packages.bridge.interfaces.permissions",
    callsign = "packages.bridge.interfaces.callsign",
    duty = "packages.bridge.interfaces.duty",
    radio = "packages.bridge.interfaces.radio",
    dispatch = "packages.bridge.interfaces.dispatch",
    mdt = "packages.bridge.interfaces.mdt",
    vehicleRegistry = "packages.bridge.interfaces.vehicle_registry",
    licenses = "packages.bridge.interfaces.licenses",
    sirens = "packages.bridge.interfaces.sirens",
    vehicleSystems = "packages.bridge.interfaces.vehicle_systems",
    database = "packages.bridge.interfaces.database",
    notify = "packages.bridge.interfaces.notify",
    patrolRegistry = "packages.bridge.interfaces.patrol_registry",
    interaction = "packages.bridge.interfaces.interaction",
}
