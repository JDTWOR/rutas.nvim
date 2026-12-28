import { Controller, Get, Post } from "@nestjs/common";

@Controller("cats")
export class CatsController {
  @Get()
  findAll() {}

  @UseGuards(AuthGuard)
  @Get([":id", "by-id/:id"])
  findOne(@Param("id") id: string) {}

  // @Delete(":id")
  @Post(ROUTE)
  create() {}
}

@Controller({ path: "dogs", version: "2" })
export class DogsController {
  @All("bark")
  async bark() {}
}
