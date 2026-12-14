-- Grænseflade: Radio. Kanaler (talegrupper), adgang og status.
-- Funktioner følger adapterens dokumenterede kapabiliteter (ADR-0021).
-- Ingen funktion må tænde spillerens mikrofon eller give prioritet ved at tvinge stemmen (beslutning 14).
--
-- Eksempel (server, NØD med valgfrit skift til nødtalegruppe):
--   if Config.Emergency.SwitchTalkgroup and Bridge.has("radio", "setChannel") then
--       local r = Bridge.Radio.SetChannel(src, Config.Emergency.Talkgroup)
--       if not r.ok then Log.warn("radio", r.err) end      -- nødkaldet fortsætter uanset
--   end
--   -- UI viser "Tal via PTT", fordi hotMic er false.

---@class SxRadioState
---@field channel? string Aktuel kanal, nil hvis slukket.
---@field disabled boolean Radioen er slået fra for spilleren.

---@class SxRadioAdapter
---@field SetChannel fun(src: SxPlayerId, channel: string): SxResult
---@field GetChannel fun(src: SxPlayerId): SxResult
---@field GetState fun(src: SxPlayerId): SxResult
---@field AddChannelCheck fun(channel: string, check: fun(src: SxPlayerId): boolean): SxResult
---@field RemoveChannelCheck fun(channel: string): SxResult
---@field GetPlayersInChannel fun(channel: string): SxResult
---@field OnTransmit fun(cb: fun(talking: boolean)) Klient.
---@field OnCallerChanged fun(cb: fun(src: SxPlayerId, talking: boolean)) Klient. Kontrakt 1.1 (afvigelse 2, fase 0.10).

---@type SxInterfaceSpec
return {
    name = "Radio",
    contract = 1,
    side = "shared",
    required = false,
    default = "none",
    adapters = {
        { id = "pma-voice", basis = "readme",
          verify = "7.0.1 (0.10): setPlayerRadio uden svar (afvist = radioChannel 0), én addChannelCheck pr. kanal, "
              .. "getPlayersInRadioChannel. State bags radioChannel, radioActive. Klient: pma-voice:radioActive, "
              .. "pma-voice:setTalkingOnRadio. voice_enableRadios = 0 slår alt fra" },
    },
    capabilities = {
        setChannel = "Kan flytte en spiller til en kanal.",
        channelAccessCheck = "Kan begrænse adgang til en kanal.",
        playersInChannel = "Kan liste spillere i en kanal.",
        radioState = "Kan læse kanal og om radioen er slået fra.",
        transmitEvents = "Klienten kan se, om spilleren sender.",
        callerId = "Kan oplyse, hvem der taler på kanalen.",
        emergencyPriority = "Har en dokumenteret nødprioritet.",
        hotMic = "Har en dokumenteret åben mikrofon. Må aldrig efterlignes ved at tvinge mikrofonen.",
    },
    functions = {
        { name = "SetChannel", side = "server", capability = "setChannel", yields = false, errors = {},
          sig = "SetChannel(src: SxPlayerId, channel: string): SxResult",
          desc = "Flytter spillerens radio til kanalen. Ændrer kanal, aldrig mikrofon." },
        { name = "GetChannel", side = "server", capability = "radioState", yields = false, errors = {},
          sig = "GetChannel(src: SxPlayerId): SxResult",
          desc = "data = kanal (string) eller nil, hvis radioen er slukket." },
        { name = "GetState", side = "server", capability = "radioState", yields = false, errors = {},
          sig = "GetState(src: SxPlayerId): SxResult",
          desc = "data = SxRadioState." },
        { name = "AddChannelCheck", side = "server", capability = "channelAccessCheck", yields = false, errors = {},
          sig = "AddChannelCheck(channel: string, check: fun(src: SxPlayerId): boolean): SxResult",
          desc = "Kun spillere, hvor check returnerer true, kan gå på kanalen." },
        { name = "RemoveChannelCheck", side = "server", capability = "channelAccessCheck", yields = false, errors = {},
          sig = "RemoveChannelCheck(channel: string): SxResult",
          desc = "Fjerner adgangskontrollen." },
        { name = "GetPlayersInChannel", side = "server", capability = "playersInChannel", yields = false, errors = {},
          sig = "GetPlayersInChannel(channel: string): SxResult",
          desc = "data = SxPlayerId[]. Tom liste betyder ingen på kanalen." },
        { name = "OnTransmit", side = "client", capability = "transmitEvents", yields = false, errors = {},
          sig = "OnTransmit(cb: fun(talking: boolean))",
          desc = "Kaldes, når den lokale spiller starter eller stopper med at sende. Kun visning." },
        { name = "OnCallerChanged", side = "client", capability = "callerId", yields = false, errors = {},
          sig = "OnCallerChanged(cb: fun(src: SxPlayerId, talking: boolean))",
          desc = "Kaldes, når en anden spiller på den lokale spillers kanal starter eller stopper med at sende. "
              .. "Kun visning af kaldenavn i RADIO. Tilføjet i kontrakt 1.1 (bagudkompatibel)." },
    },
    rules = {
        "Ingen funktion må tænde mikrofonen, give stemmeprioritet eller efterligne åben mikrofon (ADR-0021).",
        "UI viser kun funktioner, hvis kapabilitet er true. Ellers vises 'Tal via PTT'.",
        "Kanalnavne er tekst. Adapteren oversætter til scriptets format (fx tal).",
    },
}
