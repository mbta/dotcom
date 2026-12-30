/* eslint-disable @typescript-eslint/no-explicit-any */
declare module "maplibrex" {
  const MapHook: any;
  const MapManager: {
    get(mapId: string): import("maplibre-gl").Map | undefined;
  };
  const content: any;
  export { MapHook, MapManager };
  export default content;
}

declare module "maplibrex/*" {
  const content: any;
  export default content;
}
