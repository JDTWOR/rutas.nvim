package demo;

@RestController
@RequestMapping("/api/users")
public class UserController {
    // @GetMapping("/comentada")
    @GetMapping
    public List<User> all() { return null; }

    @GetMapping({"/{id}", "/by-id/{id}"})
    public User one(@PathVariable Long id) { return null; }

    @RequestMapping(value = "/legacy", method = {RequestMethod.PUT, RequestMethod.PATCH})
    public User legacy() { return null; }

    @PostMapping(path = Rutas.IMPORT)
    public void bulk() {}
}

@FeignClient("otro")
interface OtherClient {
    @GetMapping("/externa")
    String externa();
}
