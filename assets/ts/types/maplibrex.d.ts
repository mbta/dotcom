declare module "maplibrex" {
  const MapHook: any;
  const content: any;
  export { MapHook };
  export default content;
}

declare module "maplibrex/*" {
  const content: any;
  export default content;
}
