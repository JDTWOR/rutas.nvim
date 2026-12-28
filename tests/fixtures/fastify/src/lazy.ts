import { FastifyPluginAsync } from "fastify";

const plugin: FastifyPluginAsync = async (fastify) => {
  fastify.get("/", lazyIndex);
};

export default plugin;
